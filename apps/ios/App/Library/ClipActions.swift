import SwiftUI

/// What someone can do with a clip, under its title.
struct ClipActions: View {
    @Binding var clip: Clip
    /// The clip's title on a list, where the same buttons repeat down the screen.
    var subject: String?
    @Environment(Session.self) private var session

    private var shown: Clip { session.current(clip) }

    private func label(_ action: String) -> String { subject.map { "\(action), \($0)" } ?? action }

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
        count(shown.voteScore)
        voteButton("Vote down", "arrowshape.down", -1)
    }

    @ViewBuilder private var tools: some View {
        let isSaved = shown.isFavorited == true
        Button(label(isSaved ? "Remove from saved clips" : "Save clip"), systemImage: isSaved ? "bookmark.fill" : "bookmark") {
            session.save(shown, !isSaved) { clip = $0 }
        }
        .buttonStyle(.icon)
        .accessibilityValue(shown.favoriteCount?.counted("save") ?? "")
        if let saves = shown.favoriteCount { count(saves) }
        Menu(label("Watch later"), systemImage: "text.badge.plus") { KeepClipMenu(clip: shown) }.buttonStyle(.icon)
        ShareLink(label("Share clip"), item: Website.clip(clip.id), message: Text(clip.title)).buttonStyle(.icon)
    }

    /// Spoken by the button beside it.
    private func count(_ value: Int) -> some View {
        Text(value.formatted(.number.notation(.compactName)))
            .font(Theme.data)
            .foregroundStyle(Theme.textSecondary)
            .accessibilityHidden(true)
    }

    private func voteButton(_ title: String, _ image: String, _ choice: Int) -> some View {
        let isChosen = shown.userVote == choice
        return Button(label(title), systemImage: isChosen ? "\(image).fill" : image) { vote(isChosen ? 0 : choice) }
            .buttonStyle(.icon)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            .accessibilityValue(shown.voteScore.counted("point"))
    }

    private func vote(_ choice: Int) {
        session.perform("vote", failure: "Couldn't count your vote.") {
            let before = shown
            var next = before
            next.voteScore += choice - (before.userVote ?? 0)
            next.userVote = choice
            put(next)
            do {
                let result = try await session.api.vote(choice, on: clip.id)
                put(score: result.voteScore, choice: result.userVote)
            } catch {
                put(score: before.voteScore, choice: before.userVote)
                throw error
            }
        }
    }

    private func put(score: Int, choice: Int?) {
        var next = shown
        next.voteScore = score
        next.userVote = choice
        put(next)
    }

    private func put(_ next: Clip) {
        session.keep(next)
        clip = next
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
        let isSaved = session.current(clip).isFavorited == true
        Button(isSaved ? "Remove from saved clips" : "Save clip", systemImage: isSaved ? "bookmark.slash" : "bookmark") {
            session.save(clip, !isSaved)
        }
        KeepClipMenu(clip: clip)
        ShareLink("Share clip", item: Website.clip(clip.id), message: Text(clip.title))
    }
}

extension Session {
    /// Calls `update` at once, and again to put things back if the request fails.
    func save(_ clip: Clip, _ isSaved: Bool, update: @escaping @MainActor (Clip) -> Void = { _ in }) {
        let failure = isSaved ? "Couldn't save the clip." : "Couldn't remove the clip."
        perform("save clips", failure: failure) { [self] in
            let before = current(clip)
            var next = before
            next.isFavorited = isSaved
            if (before.isFavorited == true) != isSaved {
                next.favoriteCount = before.favoriteCount.map { max(0, $0 + (isSaved ? 1 : -1)) }
            }
            keep(next)
            update(next)
            do {
                try await api.save(clip.id, isSaved)
            } catch {
                var back = current(clip)
                back.isFavorited = before.isFavorited
                back.favoriteCount = before.favoriteCount
                keep(back)
                update(back)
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
