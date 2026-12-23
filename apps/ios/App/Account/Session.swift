import Foundation
import Observation

/// Who is signed in, and what the app should do about it.
@MainActor
@Observable
final class Session {
    /// A request to sign in, and what to do once that worked.
    struct Prompt: Identifiable {
        let id = UUID()
        /// Completes "Sign in to …": "save this clip".
        let purpose: String?
        let action: (@MainActor () async -> Void)?
    }

    /// A short message over the current screen.
    struct Notice: Identifiable, Equatable {
        let id = UUID()
        let text: String
        let isProblem: Bool
    }

    let api: APIClient
    private(set) var account: Account?
    /// Unread notifications, shown on the You tab.
    var unread = 0
    /// Changes when someone signs out, so every screen starts over without their data.
    private(set) var generation = 0
    var prompt: Prompt?
    var notice: Notice?
    /// The clip that someone is choosing a playlist for.
    var clipToAdd: Clip?
    /// Set when someone new has just signed in.
    var offersOnboarding = false
    private let defaults: UserDefaults
    /// Counts the changes to each part of the library, so its screens know when to load again.
    private(set) var changes: [LibraryPart: Int] = [:]

    init(api: APIClient, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
        account = api.credentials.savedAccount
    }

    var isSignedIn: Bool { account != nil }

    /// Runs while the app is open: brings the saved account up to date, and
    /// notices when the server ends the session.
    func watch() async {
        if isSignedIn { Task { await refreshAccount() } }
        for await _ in api.credentials.endings where isSignedIn {
            forget()
            show("Your session ended. Sign in again to continue.", isProblem: true)
        }
    }

    func refreshAccount() async {
        guard isSignedIn, let found = try? await api.account(), isSignedIn else { return }
        account = found
        await api.credentials.remember(found)
    }

    /// Runs `action` now, or after signing in if nobody is. It keeps running when its
    /// screen closes. If it fails, a notice says `failure`, like "Couldn't save the clip."
    func perform(_ purpose: String, failure: String, _ action: @escaping @MainActor () async throws -> Void) {
        let run: @MainActor () async -> Void = {
            do { try await action() } catch { self.show(error, failure) }
        }
        if isSignedIn {
            Task { await run() }
        } else {
            prompt = Prompt(purpose: purpose, action: run)
        }
    }

    /// Finishes signing in, then does what the person came for.
    func signIn(with tokens: TokenResponse) async throws {
        await api.credentials.begin(tokens)
        do {
            let found = try await api.account()
            await api.credentials.remember(found)
            account = found
        } catch {
            _ = await api.credentials.end()
            throw error
        }
        // Someone who signed in to do something gets on with that.
        let isPlain = prompt != nil && prompt?.purpose == nil
        let action = prompt?.action
        prompt = nil
        await action?()
        if isPlain { await offerOnboarding() }
    }

    /// Once on this device for each account, whether they finish it or skip it.
    private func offerOnboarding() async {
        guard let id = account?.id else { return }
        let key = "onboardingOffered"
        let offered = defaults.stringArray(forKey: key) ?? []
        guard !offered.contains(id.uuidString), (try? await api.needsOnboarding()) == true, account?.id == id else { return }
        defaults.set(offered + [id.uuidString], forKey: key)
        offersOnboarding = true
    }

    func signOut() async {
        let token = await api.credentials.end()
        forget()
        // If this fails, the session still ends by itself when its token expires.
        if let token { try? await api.signOut(refreshToken: token) }
    }

    func changed(_ part: LibraryPart) { changes[part, default: 0] += 1 }

    func show(_ text: String, isProblem: Bool = false) {
        notice = Notice(text: text, isProblem: isProblem)
    }

    /// Says what failed and what to do: `failure` is "Couldn't save the clip."
    func show(_ error: any Error, _ failure: String) {
        guard !(error is CancellationError) else { return }
        let error = error as? APIError ?? .invalidResponse
        if case .signedOut = error, !isSignedIn { return }
        show("\(failure) \(error.advice)", isProblem: true)
    }

    private func forget() {
        account = nil
        unread = 0
        prompt = nil
        clipToAdd = nil
        offersOnboarding = false
        generation += 1
    }
}
