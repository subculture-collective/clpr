import Foundation

/// What the first tab shows. It is kept on this device.
struct FeedChoice: Codable, Hashable, Sendable {
    enum Scope: String, Codable, CaseIterable, Sendable {
        case all = "All clips"
        case following = "Following"
    }

    enum Sort: String, Codable, CaseIterable, Sendable {
        case trending, popular, top, rising, new, discussed

        var title: String {
            switch self {
            case .trending: "Trending"
            case .popular: "Most popular"
            case .top: "Top rated"
            case .rising: "Rising"
            case .new: "Newest"
            case .discussed: "Most discussed"
            }
        }
    }

    enum Timeframe: String, Codable, CaseIterable, Sendable {
        case hour, day, week, month, year, all

        var title: String {
            switch self {
            case .hour: "Past hour"
            case .day: "Past day"
            case .week: "Past week"
            case .month: "Past month"
            case .year: "Past year"
            case .all: "All time"
            }
        }
    }

    /// A category or tag, with the name to show for it. `id` is what the API takes.
    struct Named: Codable, Hashable, Sendable, Identifiable {
        let id: String
        let name: String
    }

    var scope = Scope.all
    var sort = Sort.trending
    var timeframe = Timeframe.day
    var category: Named?
    var tag: Named?
    var length: Named?
    var language: Named?
    var hidesMature = false

    static let lengths = [
        Named(id: "duration/short", name: "Short, up to 30s"),
        Named(id: "duration/medium", name: "Medium, 31 to 90s"),
        Named(id: "duration/long", name: "Long, over 90s"),
    ]

    var usesTimeframe: Bool { sort == .top || sort == .trending }

    var sortSummary: String { usesTimeframe ? "\(sort.title) · \(title(of: timeframe))" : sort.title }

    /// Trending moves with new activity, so its longest time reaches back only as far as that was counted.
    func title(of timeframe: Timeframe) -> String {
        sort == .trending && timeframe == .all ? "Since tracking began" : timeframe.title
    }

    /// The names of the filters that are on.
    var filterNames: [String] {
        [category, tag, length, language].compactMap { $0?.name } + (hidesMature ? ["No mature clips"] : [])
    }

    mutating func clearFilters() {
        category = nil
        tag = nil
        length = nil
        language = nil
        hidesMature = false
    }

    /// Takes off the filter shown as `name`.
    mutating func remove(_ name: String) {
        if category?.name == name { category = nil }
        if tag?.name == name { tag = nil }
        if length?.name == name { length = nil }
        if language?.name == name { language = nil }
        if name == "No mature clips" { hidesMature = false }
    }

    private static let key = "feed"

    static func saved(in defaults: UserDefaults = .standard) -> FeedChoice {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(FeedChoice.self, from: $0) } ?? FeedChoice()
    }

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}

extension APIClient {
    private struct FeedResponse: Decodable {
        struct Pagination: Decodable {
            let hasMore: Bool
            let cursor: String?
        }

        let clips: [Clip]?
        let pagination: Pagination
    }

    /// The clips for `choice`. The feed filters by one tag at a time, so a choice that
    /// needs two or more asks the clip list instead, which pages by number.
    func feed(_ choice: FeedChoice, after cursor: String?) async throws -> Page<Clip, String> {
        let tags = [choice.tag, choice.length, choice.language].compactMap { $0?.id }
        var query = ["sort": choice.sort.rawValue, "limit": "20"]
        if choice.usesTimeframe { query["timeframe"] = choice.timeframe.rawValue }
        query["twitch_category_id"] = choice.category?.id

        let page: Page<Clip, String>
        if tags.count > 1 {
            let number = cursor.flatMap(Int.init) ?? 1
            query["page"] = String(number)
            query["tag"] = choice.tag?.id ?? choice.length?.id
            query["language"] = choice.language.map { String($0.id.dropFirst("lang/".count)) }
            // With a tag and a length, leave out the other lengths.
            if choice.tag != nil, let length = choice.length {
                query["exclude_tags"] = FeedChoice.lengths.map(\.id).filter { $0 != length.id }.joined(separator: ",")
            }
            let found: ClipResponse = try await get("clips", query: query)
            page = Page(items: found.data, next: found.meta.hasNext ? String(number + 1) : nil)
        } else {
            query["tag"] = tags.first
            query["cursor"] = cursor
            do {
                let found: FeedResponse = try await get("feeds/clips", query: query)
                page = Page(items: found.clips ?? [], next: found.pagination.hasMore ? found.pagination.cursor : nil)
            } catch APIError.server(status: 409, _, "RANKING_REFRESH_REQUIRED") where cursor != nil {
                // The ranking was rebuilt: start again, and the list drops the repeats.
                return try await feed(choice, after: nil)
            }
        }
        guard choice.hidesMature else { return page }
        return Page(items: page.items.filter { !$0.isNsfw }, next: page.next)
    }

    /// Clips from the creators and people the account follows.
    func followingFeed(page: Int) async throws -> ClipPage {
        struct Response: Decodable {
            struct Pagination: Decodable { let totalPages: Int }

            let data: [Clip]?
            let pagination: Pagination
        }
        let found: Response = try await get("feeds/following", query: ["page": String(page), "limit": "20"])
        return ClipPage(items: found.data ?? [], next: page < found.pagination.totalPages ? page + 1 : nil)
    }
}
