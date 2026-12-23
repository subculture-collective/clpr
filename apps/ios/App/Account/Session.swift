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
    /// Counts the changes to each part of the library, so its screens know when to load again.
    private(set) var changes: [LibraryPart: Int] = [:]
    /// Clips as they were left by a vote or a save, so every screen showing one agrees.
    private var marks: [UUID: Clip] = [:]
    @ObservationIgnored private var rowTags: [UUID: [ClipTag]] = [:]

    init(api: APIClient) {
        self.api = api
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
        let action = prompt?.action
        prompt = nil
        await action?()
    }

    func signOut() async {
        let token = await api.credentials.end()
        forget()
        // If this fails, the session still ends by itself when its token expires.
        if let token { try? await api.signOut(refreshToken: token) }
    }

    /// `clip` with any vote or save made since it was loaded.
    func current(_ clip: Clip) -> Clip {
        guard let mark = marks[clip.id] else { return clip }
        var clip = clip
        clip.voteScore = mark.voteScore
        clip.userVote = mark.userVote
        clip.isFavorited = mark.isFavorited
        clip.favoriteCount = mark.favoriteCount
        return clip
    }

    func keep(_ clip: Clip) { marks[clip.id] = clip }

    /// A clip the server has just sent on its own is newer than what was kept.
    func read(_ clip: Clip) {
        if marks[clip.id] != nil { keep(clip) }
    }

    /// The tags for a clip's row, asked for once.
    func tags(forRowOf id: UUID) async -> [ClipTag] {
        if let found = rowTags[id] { return found }
        guard let found = try? await api.tags(ofClip: id) else { return [] }
        rowTags[id] = found
        return found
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
        marks = [:]
        generation += 1
    }
}
