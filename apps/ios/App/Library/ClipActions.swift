import SwiftUI

/// What someone can do with a clip, under its title.
struct ClipActions: View {
    @Binding var clip: Clip
    @Environment(Session.self) private var session

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                votes
                Spacer(minLength: 0)
                tools
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) { votes }
                HStack(spacing: 0) { tools }
            }
        }
        // Lines the first icon up with the text above.
        .padding(.horizontal, -12)
    }

    @ViewBuilder private var votes: some View {
        voteButton("Vote up", "arrowshape.up", 1)
        Text(clip.voteScore.formatted(.number.notation(.compactName)))
            .font(Theme.data)
            .foregroundStyle(Theme.textSecondary)
            .accessibilityHidden(true)
        voteButton("Vote down", "arrowshape.down", -1)
    }

    @ViewBuilder private var tools: some View {
        let isSaved = clip.isFavorited == true
        Button(isSaved ? "Remove from saved clips" : "Save clip", systemImage: isSaved ? "bookmark.fill" : "bookmark") {
            save(!isSaved)
        }
        .buttonStyle(.icon)
        Menu("Watch later", systemImage: "text.badge.plus") { KeepClipMenu(clip: clip) }.buttonStyle(.icon)
        ShareLink("Share clip", item: Website.clip(clip.id), message: Text(clip.title)).buttonStyle(.icon)
    }

    private func voteButton(_ title: String, _ image: String, _ choice: Int) -> some View {
        let isChosen = clip.userVote == choice
        return Button(title, systemImage: isChosen ? "\(image).fill" : image) { vote(isChosen ? 0 : choice) }
            .buttonStyle(.icon)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            .accessibilityValue(clip.voteScore.counted("point"))
    }

    private func vote(_ choice: Int) {
        session.perform("vote", failure: "Couldn't count your vote.") {
            let before = (clip.voteScore, clip.userVote)
            clip.voteScore += choice - (clip.userVote ?? 0)
            clip.userVote = choice
            do {
                let result = try await session.api.vote(choice, on: clip.id)
                (clip.voteScore, clip.userVote) = (result.voteScore, result.userVote)
            } catch {
                (clip.voteScore, clip.userVote) = before
                throw error
            }
        }
    }

    private func save(_ isSaved: Bool) {
        session.save(clip, isSaved) { clip.isFavorited = $0 }
    }
}

/// Ways to watch a clip later. For menus.
struct KeepClipMenu: View {
    let clip: Clip
    @Environment(Session.self) private var session

    var body: some View {
        Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { queue(first: true) }
        Button("Add to queue", systemImage: "text.append") { queue(first: false) }
        Button("Add to playlist", systemImage: "rectangle.stack.badge.plus") {
            session.perform("add clips to a playlist", failure: "") { session.clipToAdd = clip }
        }
    }

    private func queue(first: Bool) {
        session.perform("keep a queue", failure: "Couldn't add the clip to your queue.") {
            try await session.api.addToQueue(clip.id, first: first)
            session.changed(.queue)
            session.show(first ? "Playing next in your queue." : "Added to your queue.")
        }
    }
}

/// The menu for holding a clip in a list.
struct ClipMenu: View {
    let clip: Clip
    @Environment(Session.self) private var session

    var body: some View {
        let isSaved = clip.isFavorited == true
        Button(isSaved ? "Remove from saved clips" : "Save clip", systemImage: isSaved ? "bookmark.slash" : "bookmark") {
            session.save(clip, !isSaved) { _ in }
        }
        KeepClipMenu(clip: clip)
        ShareLink("Share clip", item: Website.clip(clip.id), message: Text(clip.title))
    }
}

extension Session {
    /// Calls `update` at once, and again to put things back if the request fails.
    func save(_ clip: Clip, _ isSaved: Bool, update: @escaping @MainActor (Bool) -> Void) {
        let failure = isSaved ? "Couldn't save the clip." : "Couldn't remove the clip."
        perform("save clips", failure: failure) { [self] in
            update(isSaved)
            do {
                try await api.save(clip.id, isSaved)
            } catch {
                update(!isSaved)
                throw error
            }
            changed(.saved)
            show(isSaved ? "Saved to your library." : "Removed from your saved clips.")
        }
    }

    /// Adds `clip` to the watch history once its length has passed, or sooner if the calling task
    /// is cancelled. Twitch's player doesn't say how far it got, so this counts the time it was open.
    func recordWatching(_ clip: Clip) async {
        guard isSignedIn else { return }
        let length = max(1, Int(clip.duration ?? 30))
        let start = ContinuousClock.now
        try? await Task.sleep(for: .seconds(length))
        let seconds = min(length, Int((ContinuousClock.now - start).components.seconds))
        Task {
            // The history is a convenience; nobody needs to hear that it missed a clip.
            try? await api.recordWatching(clip.id, seconds: seconds, of: length)
            changed(.history)
        }
    }
}

struct VoteResult: Decodable, Sendable {
    let voteScore: Int
    let userVote: Int?
}

private struct WatchProgress: Encodable {
    let clipId: String
    let progressSeconds: Int
    let durationSeconds: Int
    let sessionId = "app_\(UUID().path)"
}

private struct QueueRequest: Encodable {
    let clipId: String
    let atEnd: Bool
}

extension APIClient {
    /// `choice` is 1, -1, or 0 to take a vote back.
    func vote(_ choice: Int, on clip: UUID) async throws -> VoteResult {
        let found: Envelope<VoteResult> = try await send(.post, "clips/\(clip.path)/vote", body: ["vote": choice])
        return found.data
    }

    func save(_ clip: UUID, _ isSaved: Bool) async throws {
        try await send(isSaved ? .post : .delete, "clips/\(clip.path)/favorite")
    }

    func addToQueue(_ clip: UUID, first: Bool) async throws {
        try await send(.post, "queue", body: QueueRequest(clipId: clip.path, atEnd: !first))
    }

    func recordWatching(_ clip: UUID, seconds: Int, of length: Int) async throws {
        try await send(
            .post, "watch-history",
            body: WatchProgress(clipId: clip.path, progressSeconds: seconds, durationSeconds: length)
        )
    }
}
