import SwiftUI

struct QueueView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var version = 0
    @State private var editMode = EditMode.inactive
    @State private var asksToClear = false
    @State private var isSaving = false
    @State private var saved: UUID?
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
        // The new playlist opens in a sheet, as a link does. A screen opened with
        // `navigationDestination(item:)` ignores the value links inside it, so its clips wouldn't open.
        .sheet(isPresented: $isSaving, onDismiss: openSaved) {
            NavigationStack { SaveQueueForm(save: convert) }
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
                Button("Save as a playlist", systemImage: "rectangle.stack.badge.plus") { isSaving = true }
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

    private func convert(_ request: QueuePlaylist) async throws {
        let playlist = try await api.savePlaylist(fromQueue: request)
        session.changed(.playlists)
        if request.clearQueue { session.changed(.queue) }
        saved = playlist.id
    }

    /// Only once the form has gone, as one sheet can't come up over another's way out.
    private func openSaved() {
        if let saved { session.link = .playlist(saved) }
        saved = nil
    }
}

private struct SaveQueueForm: View {
    let save: @MainActor (QueuePlaylist) async throws -> Void
    @State private var request = QueuePlaylist()

    var body: some View {
        FormSheet(
            heading: "Save as a playlist", action: "Save", failure: "Couldn't make the playlist.",
            isComplete: !request.title.trimmed.isEmpty,
            save: { [request] in
                var request = request
                request.title = request.title.trimmed
                request.description = request.description.trimmed
                try await save(request)
            },
            explain: { if case .server(status: 409, _, _) = $0 { "There are no clips to save." } else { nil } }
        ) {
            Section {
                FormField("Title", text: $request.title, limit: 100)
                FormField("Description (optional)", text: $request.description, limit: 500, isLong: true)
            } footer: {
                FormNote("The playlist starts out private.")
            }
            Section {
                Toggle("Only clips you haven't played", isOn: $request.onlyUnplayed)
                Toggle("Empty the queue too", isOn: $request.clearQueue)
            }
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

struct QueuePlaylist: Encodable, Sendable {
    var title = ""
    var description = ""
    var onlyUnplayed = false
    var clearQueue = false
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

    func savePlaylist(fromQueue request: QueuePlaylist) async throws -> SavedPlaylist {
        let made: Envelope<SavedPlaylist> = try await send(.post, "queue/convert-to-playlist", body: request)
        return made.data
    }
}
