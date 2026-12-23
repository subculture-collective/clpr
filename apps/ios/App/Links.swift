import SwiftUI

/// A page of clpr.tv that the app has too.
enum AppLink: Hashable {
    case clip(UUID), playlist(UUID), user(String), submissions, saved, search
    /// `shared` is text another app sent here.
    case submit(shared: String? = nil)
    case creator(String), topic(String), tag(String)
    case collection(UUID), countdown(day: String, series: String)

    /// Nil for any other address. Every slug is lower case, as the website makes them.
    init?(_ url: URL) {
        if let text = SharedText.read(url) {
            self = URL(string: text.firstLink).flatMap(AppLink.init) ?? .submit(shared: text)
            return
        }
        guard url.scheme == "https", url.host() == Website.home.host() else { return nil }
        let parts = url.path().split(separator: "/").map(String.init)
        let id = parts.count == 2 ? UUID(uuidString: parts[1]) : nil
        switch (parts.first, parts.count) {
        case ("clip", 2), ("clips", 2):
            guard let id else { return nil }
            self = .clip(id)
        case ("playlists", 2):
            guard let id else { return nil }
            self = .playlist(id)
        case ("user", 2): self = .user(parts[1])
        case ("submissions", 1): self = .submissions
        case ("submit", 1): self = .submit()
        case ("favorites", 1): self = .saved
        case ("search", 1): self = .search
        case ("broadcaster", 2) where parts[1].allSatisfy(\.isNumber): self = .creator(parts[1])
        case ("topics", 2), ("category", 2): self = .topic(parts[1])
        // A tag's slug has a slash in it, which the website writes either way.
        case ("tag", 2...), ("tags", 2...):
            self = .tag(parts.dropFirst().joined(separator: "/").replacing("%2F", with: "/").replacing("%2f", with: "/"))
        case ("discover", 3) where parts[1] == "lists":
            guard let id = UUID(uuidString: parts[2]) else { return nil }
            self = .collection(id)
        case ("countdowns", 3): self = .countdown(day: parts[1], series: parts[2])
        default: return nil
        }
    }
}

/// A link that someone opened. Each has an ID of its own, so opening the same one again starts its page over.
struct OpenedLink: Identifiable {
    let id = UUID()
    let link: AppLink
}

/// The app's screen for a link.
struct AppLinkView: View {
    let link: AppLink
    let api: APIClient

    var body: some View {
        switch link {
        case .clip(let id): ClipDetailView(id: id, clip: nil, api: api)
        case .playlist(let id): PlaylistView(id: id, title: "Playlist", api: api)
        case .user(let username): ProfileView(username: username)
        case .submissions: SubmissionsView(api: api)
        case .submit(let shared): SubmitView(api: api, shared: shared)
        case .saved: SavedClipsView(api: api)
        case .search: SearchView(api: api)
        case .creator(let id): CreatorView(id: id, name: "Creator", api: api)
        case .topic(let slug):
            ClipCollectionView(collection: ClipCollection(title: slug.asTitle, source: .topic(slug: slug)), api: api)
        case .tag(let slug): TagView(tag: ClipTag(slug: slug), api: api)
        case .collection(let id):
            Loaded("collection", load: { [api] in try await api.discoveryList(id: id) }) {
                CollectionView(list: $0.wrappedValue, api: api)
            }
        case .countdown(let day, let series):
            Loaded("countdown", load: { [api] in try await api.countdown(day: day, series: series) }) {
                CountdownView(edition: $0.wrappedValue, api: api)
            }
        }
    }
}

/// A link that was tapped in a comment or another app, over the screen it was tapped on.
struct AppLinkSheet: View {
    let link: AppLink
    let api: APIClient
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScreenStack {
            AppLinkView(link: link, api: api)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }.disabled(session.isUploading)
                    }
                }
                .destinations(api: api)
        }
        .id(session.generation)
        .interactiveDismissDisabled(session.isUploading)
        .sessionSheets(isOnTop: true)
    }
}

private extension ClipTag {
    /// A tag that only its slug is known of, like "game/fps-games".
    init(slug: String) {
        let name = slug.split(separator: "/").last.map { String($0).asTitle } ?? slug
        self.init(id: UUID(), name: name, slug: slug, lane: nil, displayName: nil)
    }
}

private extension String {
    /// "fps-games" as "Fps games".
    var asTitle: String { prefix(1).uppercased() + dropFirst().replacing("-", with: " ") }
}
