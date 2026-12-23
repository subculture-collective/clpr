import SwiftUI

enum PlaylistVisibility: String, Codable, CaseIterable, Sendable {
    case `private`, unlisted, `public`

    var title: String {
        switch self {
        case .private: "Private"
        case .unlisted: "Unlisted"
        case .public: "Public"
        }
    }

    var explanation: String {
        switch self {
        case .private: "Only you and the people you add can see it."
        case .unlisted: "Anyone with the link can see it."
        case .public: "Anyone can find it on clpr."
        }
    }
}

struct PlaylistDetail: Decodable, Sendable {
    enum Permission: String, Codable, CaseIterable, Sendable {
        case view, edit, admin

        var title: String {
            switch self {
            case .view: "Can view"
            case .edit: "Can edit"
            case .admin: "Can edit and add people"
            }
        }
    }

    let id: UUID
    let userId: UUID
    var title: String
    var description: String?
    var coverUrl: String?
    var visibility: PlaylistVisibility
    var likeCount: Int
    var isLiked: Bool
    var isBookmarked: Bool
    /// Set for people the owner added.
    let currentUserPermission: Permission?
    let creator: Person?
    var clips: [Clip]?

    var draft: PlaylistDraft {
        PlaylistDraft(title: title, description: description ?? "", coverUrl: coverUrl ?? "", visibility: visibility)
    }
}

struct Person: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let username: String
    let displayName: String
    let avatarUrl: URL?
    var bio: String?
}

/// What someone fills in about a playlist.
struct PlaylistDraft: Sendable {
    var title = ""
    var description = ""
    var coverUrl = ""
    var visibility = PlaylistVisibility.private

    var isComplete: Bool { !title.trimmed.isEmpty }
}

struct PlaylistsView: View {
    enum Owner: CaseIterable {
        case you, others

        var title: String { self == .you ? "Yours" : "Saved" }
        var copy: ListCopy {
            switch self {
            case .you: ListCopy(items: "playlists", emptyTitle: "No playlists yet", emptyAdvice: "Tap the plus button to make one.")
            case .others: ListCopy(items: "playlists", emptyTitle: "No saved playlists", emptyAdvice: "Tap the bookmark on a playlist to keep it here.")
            }
        }
    }

    let api: APIClient
    @Environment(Session.self) private var session
    @State private var owner = Owner.you
    @State private var isCreating = false
    @State private var opened: ClipCollection?

    var body: some View {
        PagedList(
            owner.copy, version: session.changes[.playlists, default: 0],
            fetch: { [api, owner] in try await api.playlists(of: owner, page: $0 ?? 1) }
        ) { _, playlist in
            NavigationLink(value: playlist.collection) {
                LinkRow(
                    title: playlist.title,
                    detail: [playlist.clipCount.counted("clip"), owner == .you ? playlist.visibility.title : playlist.description?.nonEmpty]
                        .compactMap(\.self).joined(separator: " · "),
                    image: .some(playlist.image)
                )
            }
        }
        .id(owner)
        .safeAreaInset(edge: .top, spacing: 0) { SegmentPicker(title: "Show", choice: $owner, name: \.title) }
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("New playlist", systemImage: "plus") { isCreating = true } }
        .sheet(isPresented: $isCreating) {
            NavigationStack {
                PlaylistForm(heading: "New playlist", action: "Create", draft: PlaylistDraft()) { draft in
                    let playlist = try await api.createPlaylist(draft)
                    session.changed(.playlists)
                    owner = .you
                    opened = ClipCollection(title: playlist.title, source: .playlist(id: playlist.id))
                }
            }
        }
        .navigationDestination(item: $opened) { ClipCollectionView(collection: $0, api: api) }
    }
}

/// Creates, edits or copies a playlist. It closes once `save` worked.
struct PlaylistForm: View {
    let heading: String
    let action: String
    @State var draft: PlaylistDraft
    /// People who were added to a playlist can't change who sees it.
    var choosesVisibility = true
    let save: @MainActor (PlaylistDraft) async throws -> Void
    @State private var isSaving = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                FormField("Title", text: $draft.title, limit: 100)
                FormField("Description (optional)", text: $draft.description, limit: 500, isLong: true)
                FormField("Link to a cover picture (optional)", text: $draft.coverUrl, limit: 255)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } footer: {
                if let problem { Text(problem).font(Theme.body).foregroundStyle(Theme.warning) }
            }
            .listRowBackground(Theme.surface)
            if choosesVisibility {
                Section {
                    Picker("Who can see it", selection: $draft.visibility) {
                        ForEach(PlaylistVisibility.allCases, id: \.self) { Text($0.title) }
                    }
                } footer: {
                    Text(draft.visibility.explanation).font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
                .listRowBackground(Theme.surface)
            }
        }
        .themedForm()
        .navigationTitle(heading)
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(isSaving)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if isSaving {
                    ProgressView().accessibilityLabel("Saving")
                } else {
                    Button(action) { submit() }.disabled(!draft.isComplete)
                }
            }
        }
    }

    private func submit() {
        isSaving = true
        problem = nil
        Task {
            do {
                try await save(draft)
                dismiss()
            } catch {
                problem = Self.problem(error as? APIError ?? .invalidResponse, draft)
            }
            isSaving = false
        }
    }

    private static func problem(_ error: APIError, _ draft: PlaylistDraft) -> String {
        if case .server(status: 400, _, _) = error, !draft.coverUrl.isEmpty {
            return "Check the link to the cover picture. It should start with https://."
        }
        return "Couldn't save the playlist. \(error.advice)"
    }
}

/// Choosing a playlist for a clip.
struct AddToPlaylistView: View {
    let clip: Clip
    let api: APIClient
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PagedList(
                ListCopy(items: "playlists", emptyTitle: "No playlists yet", emptyAdvice: "Tap New to make one for this clip."),
                fetch: { [api] in try await api.playlists(of: .you, page: $0 ?? 1) }
            ) { _, playlist in
                Button { add(to: playlist.id, playlist.title) } label: {
                    LinkRow(title: playlist.title, detail: playlist.clipCount.counted("clip"), image: .some(playlist.image))
                }
            }
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink("New") {
                        PlaylistForm(heading: "New playlist", action: "Create", draft: PlaylistDraft()) { draft in
                            let playlist = try await api.createPlaylist(draft)
                            session.changed(.playlists)
                            add(to: playlist.id, playlist.title)
                        }
                        .navigationBarBackButtonHidden()
                    }
                }
            }
        }
    }

    private func add(to id: UUID, _ title: String) {
        dismiss()
        session.perform("add clips to a playlist", failure: "Couldn't add the clip to \(title).") {
            try await api.addClips([clip.id], to: id)
            session.changed(.playlists)
            session.show("Added to \(title).")
        }
    }
}

private struct PlaylistRequest: Encodable {
    let title: String
    let description: String
    /// Left out when empty: the API can't remove a picture and refuses an empty link.
    let coverUrl: String?
    let visibility: PlaylistVisibility?

    init(_ draft: PlaylistDraft, setsVisibility: Bool = true) {
        title = draft.title.trimmed
        description = draft.description.trimmed
        coverUrl = draft.coverUrl.trimmed.nonEmpty
        visibility = setsVisibility ? draft.visibility : nil
    }
}

/// The answer after a change, which has fewer fields than a playlist that was asked for.
struct SavedPlaylist: Decodable, Sendable {
    let id: UUID
    let title: String
}

private struct PlaylistPage: Decodable {
    let data: PlaylistDetail
    let meta: ClipResponse.Meta
}

private struct ClipIDs: Encodable { let clipIds: [String] }

extension APIClient {
    func playlists(of owner: PlaylistsView.Owner, page: Int) async throws -> Page<Playlist, Int> {
        let found: ListEnvelope<Playlist> = try await get(
            owner == .you ? "playlists" : "playlists/bookmarks", query: ["page": String(page), "limit": "25"]
        )
        return found.page(page)
    }

    /// The playlist with all of its clips, so that it can be played and put in order.
    func playlist(_ id: UUID) async throws -> PlaylistDetail {
        var page = 1
        var found: PlaylistPage = try await get("playlists/\(id.path)", query: ["page": "1", "limit": "100"])
        var playlist = found.data
        while found.meta.hasNext {
            page += 1
            found = try await get("playlists/\(id.path)", query: ["page": String(page), "limit": "100"])
            playlist.clips = (playlist.clips ?? []) + (found.data.clips ?? [])
        }
        return playlist
    }

    func createPlaylist(_ draft: PlaylistDraft) async throws -> SavedPlaylist {
        let made: Envelope<SavedPlaylist> = try await send(.post, "playlists", body: PlaylistRequest(draft))
        return made.data
    }

    func updatePlaylist(_ id: UUID, _ draft: PlaylistDraft, setsVisibility: Bool) async throws {
        try await send(.patch, "playlists/\(id.path)", body: PlaylistRequest(draft, setsVisibility: setsVisibility))
    }

    func copyPlaylist(_ id: UUID, _ draft: PlaylistDraft) async throws -> SavedPlaylist {
        let made: Envelope<SavedPlaylist> = try await send(.post, "playlists/\(id.path)/copy", body: PlaylistRequest(draft))
        return made.data
    }

    func addClips(_ clips: [UUID], to playlist: UUID) async throws {
        try await send(.post, "playlists/\(playlist.path)/clips", body: ClipIDs(clipIds: clips.map(\.path)))
    }

    func reorderClips(_ clips: [UUID], in playlist: UUID) async throws {
        try await send(.put, "playlists/\(playlist.path)/clips/order", body: ClipIDs(clipIds: clips.map(\.path)))
    }

    func like(_ playlist: UUID, _ isLiked: Bool) async throws {
        try await send(isLiked ? .post : .delete, "playlists/\(playlist.path)/like")
    }

    func bookmark(_ playlist: UUID, _ isBookmarked: Bool) async throws {
        try await send(isBookmarked ? .post : .delete, "playlists/\(playlist.path)/bookmark")
    }

    /// A link that opens the playlist whoever may see it.
    func shareLink(to playlist: UUID) async throws -> URL {
        struct Link: Decodable { let shareUrl: URL }
        let found: Envelope<Link> = try await get("playlists/\(playlist.path)/share-link")
        return found.data.shareUrl
    }
}
