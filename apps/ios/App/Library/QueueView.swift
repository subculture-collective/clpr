import SwiftUI

struct QueueView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var version = 0
    @State private var editMode = EditMode.inactive
    @State private var asksToClear = false
    @State private var asksForTitle = false
    @State private var title = ""
    @State private var playback: Playback?

    var body: some View {
        Loaded("clips", version: version + session.changes[.queue, default: 0], load: { [api] in try await api.queue() }) { $items in
            list($items)
                .toolbar { if !items.isEmpty { toolbar } }
                .overlay {
                    if items.isEmpty {
                        ContentUnavailableView {
                            Text("Your queue is empty").font(Theme.title)
                        } description: {
                            Text("Hold a clip in any list, then tap Add to queue.").font(Theme.body)
                        }
                    }
                }
        }
        .navigationTitle("Queue")
        .navigationDestination(item: $playback) { PlaybackView(playback: $0, api: api) }
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Empty your queue?", isPresented: $asksToClear, titleVisibility: .visible) {
            Button("Empty queue", role: .destructive) { clear() }
        }
        .alert("Save queue as a playlist", isPresented: $asksForTitle) {
            TextField("Title", text: $title)
            Button("Save") { convert(clearing: false) }.disabled(title.trimmed.isEmpty)
            Button("Save and empty queue") { convert(clearing: true) }.disabled(title.trimmed.isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The playlist starts out private.")
        }
    }

    private func list(_ items: Binding<[QueueItem]>) -> some View {
        List {
            if !items.isEmpty {
                // In a list, a navigation link ignores its button style.
                Button("Play all") { playback = Playback(queue: items.wrappedValue) }
                    .buttonStyle(.primary)
                    .listRowInsets(.init(top: 16, leading: 16, bottom: 16, trailing: 16))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Theme.background)
            }
            ForEach(Array(items.wrappedValue.enumerated()), id: \.element.id) { index, item in
                NavigationLink(value: Playback(queue: items.wrappedValue, start: index)) {
                    LinkRow(title: item.clip.title, detail: item.clip.byline, image: .some(item.clip.picture))
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .listRowInsets(.init())
                .listRowBackground(Theme.background)
                .listRowSeparatorTint(Theme.border)
            }
            .onMove { from, to in
                guard let index = from.first else { return }
                let item = items.wrappedValue[index]
                items.wrappedValue.move(fromOffsets: from, toOffset: to)
                let position = items.wrappedValue.firstIndex { $0.id == item.id }! + 1
                change("Couldn't move the clip.") { try await api.moveQueueItem(item.id, to: position) }
            }
            .onDelete { offsets in
                let removed = offsets.map { items.wrappedValue[$0].id }
                items.wrappedValue.remove(atOffsets: offsets)
                change("Couldn't remove the clip.") {
                    for id in removed { try await api.send(.delete, "queue/\(id.path)") }
                }
            }
        }
        .listStyle(.plain)
        .themedForm()
        .environment(\.editMode, $editMode)
    }

    @ViewBuilder private var toolbar: some View {
        if editMode.isEditing {
            Button("Done") { withAnimation { editMode = .inactive } }
        } else {
            Menu("More", systemImage: "ellipsis") {
                Button("Reorder and remove clips", systemImage: "arrow.up.arrow.down") {
                    withAnimation { editMode = .active }
                }
                Button("Save as a playlist", systemImage: "rectangle.stack.badge.plus") { asksForTitle = true }
                Button("Empty queue", systemImage: "trash", role: .destructive) { asksToClear = true }
            }
        }
    }

    /// Sends a change that the list already shows. If it fails, the queue loads again.
    private func change(_ failure: String, _ request: @escaping @MainActor () async throws -> Void) {
        session.perform("change your queue", failure: failure) {
            do {
                try await request()
            } catch {
                version += 1
                throw error
            }
        }
    }

    private func clear() {
        session.perform("change your queue", failure: "Couldn't empty your queue.") {
            try await api.send(.delete, "queue")
            session.changed(.queue)
        }
    }

    private func convert(clearing: Bool) {
        let title = title.trimmed
        self.title = ""
        session.perform("make playlists", failure: "Couldn't make the playlist.") {
            try await api.savePlaylist(fromQueueAs: title, clearing: clearing)
            session.changed(.playlists)
            if clearing { session.changed(.queue) }
            session.show("Saved as \(title). Find it under Playlists.")
        }
    }
}

struct QueueItem: Identifiable, Hashable, Sendable {
    let id: UUID
    let clip: Clip
}

private struct QueueContents: Decodable {
    struct Item: Decodable {
        let id: UUID
        let clip: Clip?
    }

    let items: [Item]?
}

private struct QueueMove: Encodable {
    let itemId: String
    let newPosition: Int
}

private struct QueuePlaylist: Encodable {
    let title: String
    let clearQueue: Bool
    let onlyUnplayed = true
}

extension APIClient {
    /// Everything not played yet. A queue holds at most 500 clips.
    func queue() async throws -> [QueueItem] {
        let found: Envelope<QueueContents> = try await get("queue", query: ["limit": "500"])
        return (found.data.items ?? []).compactMap { item in item.clip.map { QueueItem(id: item.id, clip: $0) } }
    }

    /// Positions start at 1.
    func moveQueueItem(_ id: UUID, to position: Int) async throws {
        try await send(.patch, "queue/reorder", body: QueueMove(itemId: id.path, newPosition: position))
    }

    func markPlayed(queueItem id: UUID) async throws { try await send(.post, "queue/\(id.path)/played") }

    func savePlaylist(fromQueueAs title: String, clearing: Bool) async throws {
        try await send(.post, "queue/convert-to-playlist", body: QueuePlaylist(title: title, clearQueue: clearing))
    }
}
