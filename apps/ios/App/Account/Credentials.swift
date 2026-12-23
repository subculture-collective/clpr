import Foundation
import Security

/// What the app remembers about a sign-in. It is stored in the Keychain only.
struct SavedSession: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var account: Account?
}

/// The tokens that sign-in and refresh return.
struct TokenResponse: Decodable, Sendable {
    let accessToken: String
    let refreshToken: String
    /// Seconds. A refresh leaves it out.
    let expiresIn: Double?

    var expiresAt: Date { .now.addingTimeInterval(expiresIn ?? 900) }
}

protocol SessionStore: Sendable {
    func load() -> SavedSession?
    func save(_ session: SavedSession?)
}

/// Holds the signed-in session. Only one refresh runs at a time, because each
/// one replaces the refresh token.
actor Credentials {
    private var saved: SavedSession?
    private var refreshing: Task<String, any Error>?
    private let store: any SessionStore
    private let signedOut: AsyncStream<Void>.Continuation
    /// Fires when the server ends the session.
    nonisolated let endings: AsyncStream<Void>

    /// The account that was signed in when the app started.
    nonisolated let savedAccount: Account?

    init(store: any SessionStore) {
        self.store = store
        // Without an account, the app closed halfway through signing in.
        let found = store.load().flatMap { $0.account == nil ? nil : $0 }
        saved = found
        savedAccount = found?.account
        (endings, signedOut) = AsyncStream.makeStream()
    }

    var session: SavedSession? { saved }

    func begin(_ tokens: TokenResponse) {
        refreshing?.cancel()
        refreshing = nil
        replace(SavedSession(accessToken: tokens.accessToken, refreshToken: tokens.refreshToken, expiresAt: tokens.expiresAt))
    }

    func remember(_ account: Account) {
        guard var session = saved else { return }
        session.account = account
        replace(session)
    }

    /// Forgets the session and returns its refresh token, so the server can end it too.
    func end() -> String? {
        let token = saved?.refreshToken
        refreshing?.cancel()
        refreshing = nil
        replace(nil)
        return token
    }

    /// The access token to send, refreshed first if it is about to expire. The API
    /// answers some requests as if signed out when the token is old, so waiting for
    /// a 401 isn't enough. Nil when signed out.
    func accessToken(refresh: @escaping @Sendable (String) async throws -> TokenResponse) async throws -> String? {
        guard let saved else { return nil }
        if saved.expiresAt.timeIntervalSinceNow > 30 { return saved.accessToken }
        do {
            return try await renew(replacing: saved.accessToken, refresh: refresh)
        } catch let error as APIError where error == .signedOut {
            throw error
        } catch {
            // The refresh token may still be good; try again on a later request.
            return saved.accessToken
        }
    }

    /// Replaces an access token that the API refused.
    func renew(
        replacing refused: String, refresh: @escaping @Sendable (String) async throws -> TokenResponse
    ) async throws -> String {
        guard let session = saved else { throw APIError.signedOut }
        if session.accessToken != refused { return session.accessToken }
        if let refreshing { return try await refreshing.value }
        // Its own task, so leaving a screen can't cancel a refresh halfway.
        let task = Task { try await exchange(session.refreshToken, refresh: refresh) }
        refreshing = task
        defer { if refreshing == task { refreshing = nil } }
        return try await task.value
    }

    private func exchange(
        _ refreshToken: String, refresh: @Sendable (String) async throws -> TokenResponse
    ) async throws -> String {
        let tokens: TokenResponse
        do {
            tokens = try await refresh(refreshToken)
        } catch APIError.server(status: 401, _, _) {
            guard saved?.refreshToken == refreshToken else { throw CancellationError() }
            replace(nil)
            signedOut.yield()
            throw APIError.signedOut
        }
        // Someone signed out, or in as somebody else, while this was running.
        guard var session = saved, session.refreshToken == refreshToken else { throw CancellationError() }
        session.accessToken = tokens.accessToken
        session.refreshToken = tokens.refreshToken
        session.expiresAt = tokens.expiresAt
        replace(session)
        return session.accessToken
    }

    private func replace(_ session: SavedSession?) {
        saved = session
        store.save(session)
    }
}

/// Keeps the session on this device, readable only while it is unlocked, and out of backups.
struct KeychainStore: SessionStore {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "tv.clpr.app.session", kSecAttrAccount: "session"]
    }

    /// The Keychain outlives a deleted app, so a new install starts signed out.
    init(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: "hasLaunched") else { return }
        defaults.set(true, forKey: "hasLaunched")
        SecItemDelete(Self.query as CFDictionary)
    }

    func load() -> SavedSession? {
        var result: CFTypeRef?
        let query = Self.query.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(SavedSession.self, from: data)
    }

    func save(_ session: SavedSession?) {
        SecItemDelete(Self.query as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        let item = Self.query.merging([
            kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }
}

/// Keeps the session until the app closes, for tests.
final class MemoryStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var session: SavedSession?

    init(_ session: SavedSession? = nil) { self.session = session }

    func load() -> SavedSession? { lock.withLock { session } }
    func save(_ session: SavedSession?) { lock.withLock { self.session = session } }
}
