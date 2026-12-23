import SwiftUI

struct CategoryDetail: Decodable, Sendable {
    let id: UUID
    let twitchGameId: String
    let clipCount: Int
    var followerCount: Int
    var isFollowing: Bool
}

enum CategorySort: String, CaseIterable, Sendable {
    case hot, new, top, rising

    var title: String {
        switch self {
        case .hot: "Hot"
        case .new: "Newest"
        case .top: "Top rated"
        case .rising: "Rising"
        }
    }

    var usesTimeframe: Bool { self == .top || self == .rising }
}

extension APIClient {
    private struct CategoryDetailResponse: Decodable { let game: CategoryDetail }

    /// Nil when the API can't say anything about this category.
    func category(twitchID: String) async throws -> CategoryDetail? {
        do {
            let found: CategoryDetailResponse = try await get("games/\(twitchID)")
            return found.game
        } catch APIError.server(status: 404, _, _) {
            // The API can't look a category up by its Twitch number, so find its own
            // identifier in the list of busy categories first.
            var page = 1
            while page <= 3 {
                let list = try await categories(page: page)
                if let match = list.items.first(where: { $0.twitchGameId == twitchID }) {
                    let found: CategoryDetailResponse = try await get("games/\(match.id.path)")
                    return found.game
                }
                guard list.next != nil else { break }
                page += 1
            }
            return nil
        }
    }

    func clips(inCategory twitchID: String, sort: CategorySort, timeframe: FeedChoice.Timeframe, page: Int) async throws -> ClipPage {
        var query = ["twitch_category_id": twitchID, "sort": sort.rawValue, "page": String(page), "limit": "25"]
        if sort.usesTimeframe { query["timeframe"] = timeframe.rawValue }
        let found: ClipResponse = try await get("clips", query: query)
        return ClipPage(items: found.data, next: found.meta.hasNext ? page + 1 : nil)
    }

    func follow(category twitchID: String, _ follows: Bool) async throws {
        try await send(follows ? .post : .delete, "games/\(twitchID)/follow")
    }
}

/// A Twitch category: follow it, and see its clips.
struct CategoryView: View {
    let twitchID: String
    let name: String
    let api: APIClient
    @State private var detail: CategoryDetail?
    @State private var isFollowing = false
    @State private var sort = CategorySort.hot
    @State private var timeframe = FeedChoice.Timeframe.day

    var body: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: "No clips here", emptyAdvice: "\(name) has no public clips right now."),
            header: AnyView(header),
            fetch: { [api, twitchID, sort, timeframe] in
                try await api.clips(inCategory: twitchID, sort: sort, timeframe: timeframe, page: $0 ?? 1)
            }
        ) { _, clip in
            NavigationLink(value: clip) { ClipRow(clip: clip, rank: nil) }
        }
        .id("\(sort) \(timeframe)")
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        // Without the details, the page still offers to follow.
        .task {
            guard let found = try? await api.category(twitchID: twitchID) else { return }
            detail = found
            isFollowing = found.isFollowing
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(name)
                .font(Theme.title)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text("\(detail.followerCount.counted("follower")) · \(detail.clipCount.counted("clip"))")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
            }
            ToggleButton.follow(name, isOn: Binding { isFollowing } set: {
                if $0 != isFollowing { detail?.followerCount += $0 ? 1 : -1 }
                isFollowing = $0
            }) { [api, twitchID] in
                try await api.follow(category: twitchID, $0)
            }
            ClipSortMenu(sort: $sort, timeframe: $timeframe)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How to order a page's clips, and over what time where the order is about one.
struct ClipSortMenu: View {
    @Binding var sort: CategorySort
    @Binding var timeframe: FeedChoice.Timeframe

    var body: some View {
        Menu {
            Picker("Sort", selection: $sort) {
                ForEach(CategorySort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if sort.usesTimeframe {
                Picker("Time", selection: $timeframe) {
                    ForEach(FeedChoice.Timeframe.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
        } label: {
            Label(summary, systemImage: "arrow.up.arrow.down").barControl()
        }
        .accessibilityLabel("Sort: \(summary)")
    }

    private var summary: String {
        sort.usesTimeframe ? "\(sort.title) · \(timeframe.title)" : sort.title
    }
}
