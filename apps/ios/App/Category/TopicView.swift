import SwiftUI

/// A Twitch category that a topic's clips come from.
struct TopicGame: Decodable, Identifiable, Sendable {
    let twitchGameId: String
    let name: String
    let clipCount: Int

    var id: String { twitchGameId }
    var collection: ClipCollection { .init(title: name, source: .category(id: twitchGameId)) }
}

extension APIClient {
    func clips(inTopic slug: String, sort: CategorySort, timeframe: FeedChoice.Timeframe, page: Int) async throws -> ClipPage {
        var query = ["sort": sort.rawValue, "page": String(page), "limit": "25"]
        if sort.usesTimeframe { query["timeframe"] = timeframe.rawValue }
        let found: TopicClips = try await get("categories/\(slug)/clips", query: query)
        return ClipPage(items: found.clips ?? [], next: found.hasMore ? page + 1 : nil)
    }

    func categories(inTopic slug: String) async throws -> [TopicGame] {
        struct Response: Decodable { let games: [TopicGame]? }
        let found: Response = try await get("categories/\(slug)/games", query: ["limit": "10"])
        return found.games ?? []
    }
}

/// A topic's clips, and the categories they come from.
struct TopicView: View {
    let slug: String
    let name: String
    let api: APIClient
    @State private var related: [TopicGame] = []
    @State private var sort = CategorySort.hot
    @State private var timeframe = FeedChoice.Timeframe.all

    var body: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: "No clips here", emptyAdvice: "\(name) has no public clips right now."),
            header: AnyView(header),
            fetch: { [api, slug, sort, timeframe] in
                try await api.clips(inTopic: slug, sort: sort, timeframe: timeframe, page: $0 ?? 1)
            }
        ) { _, clip in
            NavigationLink(value: clip) { ClipRow(clip: clip, rank: nil) }
        }
        .id("\(sort) \(timeframe)")
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        // The clips don't need these, so the page does without them if they can't be read.
        .task { related = (try? await api.categories(inTopic: slug)) ?? [] }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name)
                .font(Theme.title)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if !related.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Related categories")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    Wrapping {
                        ForEach(related) { game in
                            NavigationLink(value: game.collection) {
                                Text("\(game.name) · \(game.clipCount.counted("clip"))").barControl()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            ClipSortMenu(sort: $sort, timeframe: $timeframe)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
