import SwiftUI

struct PlaylistView: View {
    private enum Sheet: Identifiable {
        case edit, copy, people, link(URL)

        var id: String {
            switch self {
            case .edit: "edit"
            case .copy: "copy"
            case .people: "people"
            case .link(let url): url.absoluteString
            }
        }
    }

    let id: UUID
    let title: String
    let api: APIClient
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    @State private var asksToDelete = false
    @State private var editMode = EditMode.inactive
    @State private var version = 0
    @State private var hasRemovedClips = false
    @State private var opened: ClipCollection?
    @State private var playback: Playback?

    var body: some View {
        Loaded("playlists", version: version + (session.changes[.playlists] ?? 0), load: { [api, id] in try await api.playlist(id) }) { $playlist in
            list($playlist)
                .navigationTitle(playlist.title)
                .toolbar { toolbar(playlist) }
                .sheet(item: $sheet) { sheet($0, playlist) }
                .confirmationDialog("Delete \(playlist.title)?", isPresented: $asksToDelete, titleVisibility: .visible) {
                    Button("Delete playlist", role: .destructive) { delete() }
                } message: {
                    Text("Its clips stay on clpr. You can't undo this.")
                }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { ClipCollectionView(collection: $0, api: api) }
        .navigationDestination(item: $playback) { PlaybackView(playback: $0, api: api) }
        // Not after each removal: loading again would undo one that is still on its way.
        .onDisappear {
            if hasRemovedClips { session.changed(.playlists) }
            hasRemovedClips = false
        }
    }

    private func isOwner(of playlist: PlaylistDetail) -> Bool { playlist.userId == session.account?.id }

    private func canEdit(_ playlist: PlaylistDetail) -> Bool {
        isOwner(of: playlist) || playlist.currentUserPermission == .edit || playlist.currentUserPermission == .admin
    }

    // MARK: Clips

    private func list(_ playlist: Binding<PlaylistDetail>) -> some View {
        let clips = playlist.wrappedValue.clips ?? []
        let canEdit = canEdit(playlist.wrappedValue)
        return List {
            header(playlist, clips)
                .listRowInsets(.init(top: 12, leading: 16, bottom: 16, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(Theme.background)
            ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                NavigationLink(value: Playback(title: playlist.wrappedValue.title, clips: clips, start: index)) {
                    LinkRow(title: clip.title, detail: clip.byline, image: .some(clip.picture))
                }
                .navigationLinkIndicatorVisibility(.hidden)
                .contextMenu { ClipMenu(clip: clip) }
                .listRowInsets(.init())
                .listRowBackground(Theme.background)
                .listRowSeparatorTint(Theme.border)
            }
            .onMove(perform: canEdit ? { move(playlist, $0, $1) } : nil)
            .onDelete(perform: canEdit ? { remove(playlist, $0) } : nil)
        }
        .listStyle(.plain)
        .themedForm()
        .environment(\.editMode, $editMode)
    }

    private func move(_ playlist: Binding<PlaylistDetail>, _ from: IndexSet, _ to: Int) {
        change(playlist, "Couldn't move the clip.") { clips in
            clips.move(fromOffsets: from, toOffset: to)
            let order = clips.map(\.id)
            return { try await api.reorderClips(order, in: id) }
        }
    }

    private func remove(_ playlist: Binding<PlaylistDetail>, _ offsets: IndexSet) {
        change(playlist, "Couldn't remove the clip.") { clips in
            let removed = offsets.map { clips[$0].id }
            clips.remove(atOffsets: offsets)
            hasRemovedClips = true
            return { for clip in removed { try await api.send(.delete, "playlists/\(id.path)/clips/\(clip.path)") } }
        }
    }

    /// Changes the clips at once, then tells the API. If that fails, the playlist loads again.
    private func change(
        _ playlist: Binding<PlaylistDetail>, _ failure: String,
        _ edit: (inout [Clip]) -> @MainActor () async throws -> Void
    ) {
        var clips = playlist.wrappedValue.clips ?? []
        let request = edit(&clips)
        playlist.wrappedValue.clips = clips
        session.perform("change playlists", failure: failure) {
            do {
                try await request()
            } catch {
                version += 1
                throw error
            }
        }
    }

    // MARK: Header

    private func header(_ playlist: Binding<PlaylistDetail>, _ clips: [Clip]) -> some View {
        let value = playlist.wrappedValue
        return VStack(alignment: .leading, spacing: 12) {
            if let description = value.description?.nonEmpty {
                Text(description).foregroundStyle(Theme.textSecondary)
            }
            HStack(spacing: 8) {
                badge(value.visibility.title)
                if value.scriptId != nil { badge("Auto-updated") }
            }
            Text(facts(value, clips)).font(Theme.data).foregroundStyle(Theme.textTertiary)
            HStack(spacing: 0) {
                toggle(playlist, \.isLiked, ("Like playlist", "Unlike playlist"), "heart", "like playlists") {
                    playlist.wrappedValue.likeCount += $0 ? 1 : -1
                } request: { try await api.like(id, $0) }
                    .accessibilityValue(value.likeCount.counted("like"))
                Text(value.likeCount.formatted()).font(Theme.data).foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                toggle(playlist, \.isBookmarked, ("Save playlist", "Remove from saved playlists"), "bookmark", "save playlists") {
                    playlist.wrappedValue.bookmarkCount? += $0 ? 1 : -1
                    session.show($0 ? "Saved to your library." : "Removed from your saved playlists.")
                } request: {
                    try await api.bookmark(id, $0)
                    session.changed(.playlists)
                }
                .accessibilityValue(value.bookmarkCount?.counted("save") ?? "")
                if let count = value.bookmarkCount {
                    Text(count.formatted()).font(Theme.data).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
                }
                if value.visibility != .private {
                    ShareLink("Share playlist", item: Website.playlist(id), message: Text(value.title)).buttonStyle(.icon)
                }
            }
            .padding(.horizontal, -12)
            if clips.isEmpty {
                Text(canEdit(value) ? "No clips yet. Tap Watch later on a clip to add it here." : "No clips yet.")
                    .foregroundStyle(Theme.textSecondary)
            } else {
                // In a list, a navigation link ignores its button style.
                Button("Play all") { playback = Playback(title: value.title, clips: clips) }.buttonStyle(.primary)
            }
        }
        // Without this, tapping the row anywhere presses every button in it.
        .buttonStyle(.borderless)
    }

    private func facts(_ playlist: PlaylistDetail, _ clips: [Clip]) -> String {
        let seconds = clips.compactMap(\.duration).reduce(0, +)
        return [
            clips.count.counted("clip"),
            seconds < 1 ? nil : Duration.seconds(seconds)
                .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2)),
            playlist.creator.map { "by \($0.displayName)" },
            playlist.createdAt.map { "created \($0.formatted(.relative(presentation: .named)))" },
        ].compactMap(\.self).joined(separator: " · ")
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(Theme.data)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .border(Theme.border)
    }

    private func toggle(
        _ playlist: Binding<PlaylistDetail>, _ value: WritableKeyPath<PlaylistDetail, Bool>,
        _ titles: (off: String, on: String), _ image: String, _ purpose: String,
        changed: @escaping @MainActor (Bool) -> Void, request: @escaping @MainActor (Bool) async throws -> Void
    ) -> some View {
        let isOn = playlist.wrappedValue[keyPath: value]
        return Button(isOn ? titles.on : titles.off, systemImage: isOn ? "\(image).fill" : image) {
            session.perform(purpose, failure: "Couldn't \(isOn ? titles.on.lowercased() : titles.off.lowercased()).") {
                playlist.wrappedValue[keyPath: value] = !isOn
                changed(!isOn)
                do {
                    try await request(!isOn)
                } catch {
                    playlist.wrappedValue[keyPath: value] = isOn
                    changed(isOn)
                    throw error
                }
            }
        }
        .buttonStyle(.icon)
    }

    // MARK: Changing the playlist

    @ViewBuilder private func toolbar(_ playlist: PlaylistDetail) -> some View {
        if editMode.isEditing {
            Button("Done") { withAnimation { editMode = .inactive } }
        } else {
            Menu("More", systemImage: "ellipsis") {
                if canEdit(playlist) {
                    Button("Edit details", systemImage: "pencil") { sheet = .edit }
                    if playlist.clips?.isEmpty == false {
                        Button("Reorder and remove clips", systemImage: "arrow.up.arrow.down") {
                            withAnimation { editMode = .active }
                        }
                    }
                    if playlist.visibility == .private {
                        Button("Share a private link", systemImage: "link") { shareLink() }
                    }
                }
                if isOwner(of: playlist) || playlist.currentUserPermission != nil {
                    Button("People", systemImage: "person.2") { sheet = .people }
                }
                Button("Make a copy", systemImage: "doc.on.doc") {
                    session.perform("copy playlists", failure: "") { sheet = .copy }
                }
                if isOwner(of: playlist) {
                    Button("Delete playlist", systemImage: "trash", role: .destructive) { asksToDelete = true }
                }
            }
        }
    }

    @ViewBuilder private func sheet(_ sheet: Sheet, _ playlist: PlaylistDetail) -> some View {
        NavigationStack {
            switch sheet {
            case .edit:
                PlaylistForm(
                    heading: "Edit playlist", action: "Save", draft: playlist.draft, choosesVisibility: isOwner(of: playlist)
                ) { draft in
                    try await api.updatePlaylist(id, draft, setsVisibility: isOwner(of: playlist))
                    session.changed(.playlists)
                }
            case .copy:
                PlaylistForm(heading: "Copy playlist", action: "Copy", draft: PlaylistDraft(
                    title: String("Copy of \(playlist.title)".prefix(100)), description: playlist.description ?? "",
                    coverUrl: playlist.coverUrl ?? ""
                )) { draft in
                    let copy = try await api.copyPlaylist(id, draft)
                    session.changed(.playlists)
                    opened = ClipCollection(title: copy.title, source: .playlist(id: copy.id))
                }
            case .people:
                CollaboratorsView(
                    playlist: id, api: api,
                    canManage: isOwner(of: playlist) || playlist.currentUserPermission == .admin
                )
            case .link(let url):
                PrivateLinkView(url: url)
            }
        }
    }

    private func shareLink() {
        session.perform("share playlists", failure: "Couldn't make a link.") {
            sheet = .link(try await api.shareLink(to: id))
        }
    }

    private func delete() {
        session.perform("delete playlists", failure: "Couldn't delete the playlist.") {
            try await api.send(.delete, "playlists/\(id.path)")
            session.changed(.playlists)
            session.show("Playlist deleted.")
            dismiss()
        }
    }
}

private struct PrivateLinkView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Anyone with this link can see the playlist, even though it's private.")
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
            ShareLink("Share link", item: url).labelStyle(.titleOnly).buttonStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.background)
        .navigationTitle("Private link")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        .presentationDetents([.medium])
    }
}

extension Clip {
    /// Channel and length, for a small row.
    var byline: String {
        let length = duration.map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) }
        return [broadcasterName, length].compactMap(\.self).joined(separator: " · ")
    }
}
