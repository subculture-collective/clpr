import SwiftUI

/// A set of clips someone put together, which can be followed and bookmarked.
/// The website calls these collections; the API calls them discovery lists.
struct DiscoveryList: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let description: String?
    let clipCount: Int
    var followerCount: Int
    var isFollowing: Bool
    var isBookmarked: Bool
    let previewClips: [Playlist.Preview]?

    var image: URL? { previewClips?.first { !$0.isNsfw && $0.thumbnailUrl != nil }?.thumbnailUrl }
}

extension APIClient {
    func discoveryLists(offset: Int) async throws -> Page<DiscoveryList, Int> {
        let found: [DiscoveryList]? = try await get("discovery-lists", query: ["limit": "20", "offset": String(offset)])
        let lists = found ?? []
        return Page(items: lists, next: lists.count == 20 ? offset + lists.count : nil)
    }

    func discoveryList(id: UUID) async throws -> DiscoveryList {
        try await get("discovery-lists/\(id.path)")
    }

    func clips(inList id: UUID, offset: Int) async throws -> ClipPage {
        struct Response: Decodable {
            let clips: [Clip]?
            let hasMore: Bool
        }
        let found: Response = try await get(
            "discovery-lists/\(id.path)/clips", query: ["limit": "20", "offset": String(offset)]
        )
        let clips = found.clips ?? []
        return ClipPage(items: clips, next: found.hasMore ? offset + clips.count : nil)
    }

    func follow(list id: UUID, _ follows: Bool) async throws {
        try await send(follows ? .post : .delete, "discovery-lists/\(id.path)/follow")
    }

    func bookmark(list id: UUID, _ bookmarks: Bool) async throws {
        try await send(bookmarks ? .post : .delete, "discovery-lists/\(id.path)/bookmark")
    }
}

struct CollectionsView: View {
    let api: APIClient

    var body: some View {
        PagedList(
            ListCopy(items: "collections", emptyTitle: "No collections yet", emptyAdvice: "Check back later."),
            fetch: { [api] in try await api.discoveryLists(offset: $0 ?? 0) }
        ) { _, list in
            NavigationLink(value: list) {
                LinkRow(
                    title: list.name,
                    detail: [list.clipCount.counted("clip"), list.description].compactMap(\.self).joined(separator: " · "),
                    image: .some(list.image)
                )
            }
        }
    }
}

struct CollectionView: View {
    let api: APIClient
    @State private var list: DiscoveryList

    init(list: DiscoveryList, api: APIClient) {
        self.api = api
        _list = State(initialValue: list)
    }

    var body: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: "No clips here", emptyAdvice: "This collection has no public clips right now."),
            header: AnyView(header),
            fetch: { [api, id = list.id] in try await api.clips(inList: id, offset: $0 ?? 0) }
        ) { _, clip in
            NavigationLink(value: clip) { ClipRow(clip: clip, rank: nil) }
        }
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.inline)
        // The list's row can be old, and was read before any sign-in.
        .task {
            if let found = try? await api.discoveryList(id: list.id) { list = found }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(list.name)
                .font(Theme.title)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let description = list.description, !description.isEmpty {
                Text(description).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            Text("\(list.clipCount.counted("clip")) · \(list.followerCount.counted("follower"))")
                .font(Theme.data)
                .foregroundStyle(Theme.textTertiary)
            ToggleButton.follow(list.name, isOn: Binding { list.isFollowing } set: {
                if $0 != list.isFollowing { list.followerCount += $0 ? 1 : -1 }
                list.isFollowing = $0
            }) { [api, id = list.id] in
                try await api.follow(list: id, $0)
            }
            ToggleButton(
                isOn: $list.isBookmarked, titles: ("Bookmark", "Remove bookmark"),
                actions: ("bookmark this collection", "remove this bookmark")
            ) { [api, id = list.id] in
                try await api.bookmark(list: id, $0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
