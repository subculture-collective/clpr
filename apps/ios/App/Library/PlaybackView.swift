import SwiftUI

/// Clips to play one after another.
struct Playback: Hashable {
    struct Entry: Hashable {
        var clip: Clip
        var queueItem: UUID?
    }

    let title: String
    let entries: [Entry]
    let start: Int

    init(title: String, clips: [Clip], start: Int = 0) {
        self.title = title
        entries = clips.map { Entry(clip: $0) }
        self.start = start
    }

    init(queue: [QueueItem], start: Int = 0) {
        title = "Queue"
        entries = queue.map { Entry(clip: $0.clip, queueItem: $0.id) }
        self.start = start
    }
}

/// Plays clips in order. Twitch's player can't say when a clip ends, so the next one starts once
/// the clip's length and a few seconds to load it have passed. An uploaded clip does say.
struct PlaybackView: View {
    private struct Countdown: Equatable {
        let index: Int
        let isRunning: Bool
    }

    let title: String
    let api: APIClient
    @State private var entries: [Playback.Entry]
    @State private var index: Int
    @State private var secondsLeft: Int
    @State private var isPlaying = true
    @State private var showsPlayer = false
    @State private var isPaused = false
    @State private var isShuffled = false
    @State private var loops = false
    @State private var comments: CommentsRoute?
    @State private var openedClip: Clip?
    @Environment(Session.self) private var session
    @Environment(\.scenePhase) private var phase

    init(playback: Playback, api: APIClient) {
        title = playback.title
        self.api = api
        _entries = State(initialValue: playback.entries)
        _index = State(initialValue: playback.start)
        _secondsLeft = State(initialValue: Self.length(of: playback.entries[playback.start].clip))
    }

    var body: some View {
        let clip = entries[index].clip
        let countdown = Countdown(index: index, isRunning: showsPlayer && !isPaused && !clip.saysWhenItEnds)
        ClipStage(clip: clip, isPlaying: $isPlaying, onPlayerChange: { showsPlayer = $0 }, onEnd: finish) {
            if entries.count > 1 {
                previousButton
                nextButton
                pauseButton
                shuffleButton
                loopButton
            }
            if countdown.isRunning, hasNext {
                Text("\(secondsLeft) s").font(Theme.data).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            }
        } details: {
            details(clip, isRunning: countdown.isRunning)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        // Not links with values: this screen ignores those when it was opened as an item, as "Play all" does.
        .navigationDestination(item: $comments) { CommentsScreen(clipID: $0.clipID, api: api) }
        .navigationDestination(item: $openedClip) { ClipDetailView(id: $0.id, clip: $0, api: api) }
        .task(id: countdown) { await count(countdown) }
        .task(id: clip.id) {
            // Lists leave out the person's own vote.
            let index = index
            guard let found = try? await api.clip(id: clip.id) else { return }
            entries[index].clip = found
            session.read(found)
        }
        // The clip starts from its beginning again after something covered it.
        .onChange(of: isPlaying) { if isPlaying { secondsLeft = Self.length(of: clip) } }
        // Twitch stops the clip in the background.
        .onChange(of: phase) { if phase == .background { isPaused = true } }
    }

    /// Shuffle and loop keep going after the last clip.
    private var hasNext: Bool { entries.count > 1 && (isShuffled || loops || index + 1 < entries.count) }

    private func playNext() {
        let others = entries.indices.filter { $0 != index }
        let next = isShuffled ? others.randomElement()! : (index + 1) % entries.count
        markPlayed()
        play(next)
    }

    private static func length(of clip: Clip) -> Int { Int((clip.length ?? 30).rounded(.up)) + 3 }

    private func count(_ countdown: Countdown) async {
        guard countdown.isRunning else { return }
        while secondsLeft > 0 {
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            secondsLeft -= 1
        }
        finish()
    }

    private func finish() {
        if hasNext, !isPaused { playNext() } else { markPlayed() }
    }

    private func play(_ next: Int) {
        if next > index { markPlayed() }
        index = next
        secondsLeft = Self.length(of: entries[next].clip)
        isPlaying = true
    }

    private func markPlayed() {
        guard let item = entries[index].queueItem else { return }
        entries[index].queueItem = nil
        Task {
            // A clip that stays in the queue is harmless.
            try? await api.markPlayed(queueItem: item)
            session.changed(.queue)
        }
    }

    // MARK: Controls

    private var previousButton: some View {
        Button("Previous clip", systemImage: "backward.end") { play(index - 1) }.buttonStyle(.icon).disabled(index == 0)
    }

    private var nextButton: some View {
        Button("Next clip", systemImage: "forward.end", action: playNext).buttonStyle(.icon).disabled(!hasNext)
    }

    private var shuffleButton: some View {
        Button(isShuffled ? "Turn off shuffle" : "Turn on shuffle", systemImage: isShuffled ? "shuffle.circle.fill" : "shuffle") {
            isShuffled.toggle()
        }
        .buttonStyle(.icon)
    }

    private var loopButton: some View {
        Button(loops ? "Turn off loop" : "Turn on loop", systemImage: loops ? "repeat.circle.fill" : "repeat") {
            loops.toggle()
        }
        .buttonStyle(.icon)
    }

    private var pauseButton: some View {
        Button(isPaused ? "Turn on autoplay" : "Turn off autoplay", systemImage: isPaused ? "play.circle" : "pause.circle") {
            isPaused.toggle()
        }
        .buttonStyle(.icon)
        .disabled(!hasNext)
    }

    private func details(_ clip: Clip, isRunning: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(clip.title)
                    .font(Theme.title)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("\(index + 1) of \(entries.count) · \(clip.byline)")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                if entries.count > 1 {
                    HStack(spacing: 0) {
                        previousButton
                        nextButton
                        pauseButton
                        shuffleButton
                        loopButton
                    }
                    .padding(.horizontal, -12)
                    Text(status(isRunning: isRunning)).font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
                ClipActions(clip: $entries[index].clip)
                Button(clip.commentCount.map { $0 == 0 ? "Comments" : "Comments (\($0))" } ?? "Comments") {
                    comments = CommentsRoute(clipID: clip.id)
                }
                .buttonStyle(.secondary)
                Button("Open clip page") { openedClip = clip }.buttonStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            LazyVStack(spacing: 0) {
                ForEach(index + 1..<entries.count, id: \.self) { next in
                    Rectangle().fill(Theme.border).frame(height: 1)
                    Button { play(next) } label: {
                        LinkRow(title: entries[next].clip.title, detail: entries[next].clip.byline, image: .some(entries[next].clip.picture))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func status(isRunning: Bool) -> String {
        if !hasNext { return "Last clip" }
        if isPaused { return "Autoplay is off" }
        if entries[index].clip.saysWhenItEnds { return "Autoplay is on" }
        return isRunning ? "Next clip in \(secondsLeft) s" : "Autoplay is on"
    }
}
