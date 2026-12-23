import SwiftUI

/// The parts of the library that screens load again after a change.
enum LibraryPart { case saved, playlists, smart, queue, history }

struct LibraryView: View {
    let api: APIClient
    @Environment(Session.self) private var session

    var body: some View {
        NavigationStack {
            Group {
                if session.isSignedIn { parts } else { invitation }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Library")
            .destinations(api: api)
            // Links with values stop working in a screen that was opened without one.
            .navigationDestination(for: LibraryPart.self) { part in
                switch part {
                case .saved: SavedClipsView(api: api)
                case .playlists: PlaylistsView(api: api)
                case .smart: SmartPlaylistsView(api: api)
                case .queue: QueueView(api: api)
                case .history: HistoryView(api: api)
                }
            }
        }
    }

    private var parts: some View {
        ScrollView {
            VStack(spacing: 0) {
                part(.saved, "Saved clips", "Every clip you save.")
                part(.playlists, "Playlists", "Yours, and the ones you save.")
                part(.smart, "Smart playlists", "New ones made for you, by your rules.")
                part(.queue, "Queue", "What to watch next.")
                part(.history, "Watch history", "What you've played.")
            }
        }
    }

    @ViewBuilder private func part(_ part: LibraryPart, _ title: String, _ detail: String) -> some View {
        NavigationLink(value: part) { LinkRow(title: title, detail: detail) }.buttonStyle(.plain)
        Rectangle().fill(Theme.border).frame(height: 1)
    }

    private var invitation: some View {
        ContentUnavailableView {
            Text("Your clips, kept").font(Theme.title)
        } description: {
            Text("Sign in to save clips, build playlists, line up a queue, and find what you watched.").font(Theme.body)
        } actions: {
            Button("Sign in with Twitch") { session.prompt = .init(purpose: nil, action: nil) }.buttonStyle(.primary)
        }
    }
}

struct SavedClipsView: View {
    enum Order: String, CaseIterable {
        case newest, top, discussed

        var title: String {
            switch self {
            case .newest: "Recently saved"
            case .top: "Most points"
            case .discussed: "Most comments"
            }
        }
    }

    let api: APIClient
    @Environment(Session.self) private var session
    @State private var order = Order.newest

    var body: some View {
        ClipList(
            emptyTitle: "No saved clips", emptyAdvice: "Tap the bookmark under a clip to keep it here.",
            version: session.changes[.saved, default: 0],
            fetch: { [api, order] in try await api.savedClips(by: order, page: $0) }
        )
        .id(order)
        .navigationTitle("Saved clips")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("Sort", systemImage: "arrow.up.arrow.down") {
                Picker("Sort", selection: $order) {
                    ForEach(Order.allCases, id: \.self) { Text($0.title) }
                }
            }
        }
    }
}

struct HistoryView: View {
    enum Filter: String, CaseIterable {
        case all = "all", unfinished = "in-progress", finished = "completed"

        var title: String {
            switch self {
            case .all: "All"
            case .unfinished: "Unfinished"
            case .finished: "Finished"
            }
        }
    }

    let api: APIClient
    @Environment(Session.self) private var session
    @State private var filter = Filter.all
    @State private var asksToClear = false

    var body: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: "Nothing here yet", emptyAdvice: "Clips you play show up here."),
            version: session.changes[.history, default: 0], section: \.day,
            fetch: { [api, filter] start in try await api.history(filter, from: start ?? 0) }
        ) { _, entry in
            if let clip = entry.clip {
                NavigationLink(value: clip) {
                    LinkRow(
                        title: clip.title, detail: entry.detail, image: .some(clip.picture),
                        watched: entry.completed ? 100 : entry.progressPercent,
                        prompt: entry.completed ? nil : "Resume"
                    )
                }
                .contextMenu { ClipMenu(clip: clip) }
            }
        }
        .id(filter)
        .safeAreaInset(edge: .top, spacing: 0) { SegmentPicker(title: "Show", choice: $filter, name: \.title) }
        .navigationTitle("Watch history")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Clear history", systemImage: "trash") { asksToClear = true }
                .confirmationDialog("Clear your watch history?", isPresented: $asksToClear, titleVisibility: .visible) {
                    Button("Clear history", role: .destructive) { clear() }
                } message: {
                    Text("This removes every clip from it, here and on clpr.tv.")
                }
        }
    }

    private func clear() {
        session.perform("clear your history", failure: "Couldn't clear your history.") {
            try await api.send(.delete, "watch-history")
            session.changed(.history)
        }
    }
}

/// A few choices side by side, under the navigation bar.
struct SegmentPicker<Choice: Hashable & CaseIterable>: View where Choice.AllCases: RandomAccessCollection {
    let title: String
    @Binding var choice: Choice
    let name: (Choice) -> String

    var body: some View {
        Picker(title, selection: $choice) {
            ForEach(Choice.allCases, id: \.self) { Text(name($0)) }
        }
        .pickerStyle(.segmented)
        .padding(16)
        .background(Theme.background)
    }
}

struct WatchedClip: Decodable, Identifiable, Sendable {
    let id: UUID
    let clip: Clip?
    let progressPercent: Double
    var progressSeconds: Int?
    var durationSeconds: Int?
    let completed: Bool
    let watchedAt: Date

    var progress: String {
        if completed { return "Finished" }
        let percent = "\(Int(progressPercent)) percent watched"
        guard let progressSeconds, let durationSeconds, durationSeconds > 0 else { return percent }
        func clock(_ seconds: Int) -> String { Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)) }
        return "\(clock(progressSeconds)) of \(clock(durationSeconds)) · \(percent)"
    }

    /// Who and what it showed, how far the person got and when.
    var detail: String {
        [
            [clip?.broadcasterName, clip?.gameName].compactMap(\.self).joined(separator: " · "),
            progress,
            "Watched \(watchedAt.formatted(date: .omitted, time: .shortened))",
        ].joined(separator: "\n")
    }

    /// "Today", "Yesterday" or a date.
    var day: String {
        let format = DateFormatter()
        format.dateStyle = .long
        format.doesRelativeDateFormatting = true
        return format.string(from: watchedAt)
    }
}

extension Clip {
    /// The picture for a small row; mature clips have none.
    var picture: URL? { isNsfw ? nil : thumbnailUrl }
}

private struct HistoryResponse: Decodable {
    let history: [WatchedClip]?
    var hasMore: Bool?
}

extension APIClient {
    func savedClips(by order: SavedClipsView.Order, page: Int) async throws -> ClipPage {
        let found: ListEnvelope<Clip> = try await get(
            "favorites", query: ["sort": order.rawValue, "page": String(page), "limit": "25"]
        )
        return found.page(page)
    }

    func history(_ filter: HistoryView.Filter, from start: Int) async throws -> Page<WatchedClip, Int> {
        let found: HistoryResponse = try await get(
            "watch-history", query: ["filter": filter.rawValue, "limit": "50", "offset": String(start)]
        )
        return Page(items: (found.history ?? []).filter { $0.clip != nil }, next: found.hasMore == true ? start + 50 : nil)
    }
}
