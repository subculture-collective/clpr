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
    /// A page of clpr.tv that someone tapped a link to.
    var link: OpenedLink?
    /// The submit screen that was opened last. Nothing may replace it while its video uploads.
    weak var submitting: SubmitModel?
    var isUploading: Bool { submitting?.isUploading ?? false }
    /// Counts the changes to each part of the library, so its screens know when to load again.
    private(set) var changes: [LibraryPart: Int] = [:]
    /// Clips as they were left by a vote or a save, so every screen showing one agrees.
    private var marks: [UUID: Clip] = [:]
    @ObservationIgnored private var rowTags: [UUID: [ClipTag]] = [:]
    /// Set after a first sign-in by someone who hasn't chosen what they want to see.
    var offersInterests = false
    /// Counts the decisions made on the moderation screens, so their lists load again.
    var moderationVersion = 0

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
        forgetDrafts()
        // If this fails, the session still ends by itself when its token expires.
        if let token { try? await api.signOut(refreshToken: token) }
    }

    /// `clip` with any vote or save made since it was loaded.
    func current(_ clip: Clip) -> Clip {
        guard let mark = marks[clip.id] else { return clip }
        var clip = clip
        clip.voteScore = mark.voteScore
        clip.userVote = mark.userVote
        // A list that doesn't say whether a clip is saved leaves what is known alone.
        clip.isFavorited = mark.isFavorited ?? clip.isFavorited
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

    func signOutEverywhere() async throws {
        try await api.send(.post, "auth/logout-all")
        _ = await api.credentials.end()
        forget()
        forgetDrafts()
        show("Signed out everywhere.")
    }

    /// A screen that can't be loaded isn't worth interrupting anyone for.
    func offerInterests() async {
        guard let found = try? await api.interests(), !found.onboardingCompleted, isSignedIn else { return }
        offersInterests = true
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

    /// Comments and submissions that weren't sent aren't for the next person to read or send.
    private func forgetDrafts() {
        for key in [CommentsModel.draftsKey, SubmissionDraft.key] { UserDefaults.standard.removeObject(forKey: key) }
    }

    private func forget() {
        account = nil
        unread = 0
        prompt = nil
        offersInterests = false
        clipToAdd = nil
        marks = [:]
        generation += 1
    }
}
