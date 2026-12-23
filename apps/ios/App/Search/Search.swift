import Foundation

/// One search: the words and how to narrow them. Saved ones are kept on this device.
struct SearchRequest: Codable, Hashable, Sendable {
    /// Raw values are the API's query parameters.
    enum Scope: String, Codable, CaseIterable, Sendable {
        case everything = "q"
        /// Clips whose transcript contains exactly these words, in this order.
        case said

        var title: String { self == .everything ? "Everything" : "Said in clip" }

        var emptyAdvice: String {
            switch self {
            case .everything: "Check the spelling or try fewer words."
            case .said: "No transcript has those exact words. Try fewer words."
            }
        }
    }

    /// Which kind of result to list.
    enum Kind: String, Codable, CaseIterable, Sendable {
        case all, clips, creators, categories = "twitch_categories", tags

        var title: String {
            switch self {
            case .all: "All"
            case .clips: "Clips"
            case .creators: "Creators"
            case .categories: "Categories"
            case .tags: "Tags"
            }
        }
    }

    enum Sort: String, Codable, CaseIterable, Sendable {
        case relevance, recent, popular

        var title: String { rawValue.capitalized }
    }

    enum Age: String, Codable, CaseIterable, Sendable {
        case any, hour, day, week, month

        var title: String {
            switch self {
            case .any: "Any time"
            case .hour: "Past hour"
            case .day: "Past day"
            case .week: "Past week"
            case .month: "Past month"
            }
        }

        var seconds: TimeInterval? {
            switch self {
            case .any: nil
            case .hour: 3600
            case .day: 86_400
            case .week: 7 * 86_400
            case .month: 30 * 86_400
            }
        }
    }

    var text = ""
    var scope = Scope.everything
    var type = Kind.all
    var sort = Sort.relevance
    var age = Age.any
    var category: FeedChoice.Named?
    var language: FeedChoice.Named?
    /// What someone called it when saving it.
    var name: String?

    /// What is searched, whatever it is called.
    var unnamed: SearchRequest {
        var unnamed = self
        unnamed.name = nil
        return unnamed
    }

    /// The words as the API takes them: it accepts up to 200 characters.
    var words: String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }

    /// A spoken phrase is only ever found in clips.
    var shown: Kind { scope == .said ? .clips : type }

    /// Sorting and filtering apply to clips.
    var narrowsClips: Bool { shown == .all || shown == .clips }

    var filterNames: [String] {
        [age == .any ? nil : age.title, category?.name, language?.name].compactMap(\.self)
    }

    mutating func clearFilters() {
        age = .any
        category = nil
        language = nil
    }

    /// Takes off the filter shown as `name`.
    mutating func remove(_ name: String) {
        if age.title == name { age = .any }
        if category?.name == name { category = nil }
        if language?.name == name { language = nil }
    }

    /// What tells this search apart from others with the same words.
    var summary: String {
        ([
            scope == .said ? scope.title : nil,
            scope == .everything && type != .all ? type.title : nil,
            sort == .relevance ? nil : sort.title,
        ].compactMap(\.self) + filterNames).joined(separator: " · ")
    }

    private static let key = "savedSearches"

    static func saved(in defaults: UserDefaults = .standard) -> [SearchRequest] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([SearchRequest].self, from: $0) } ?? []
    }

    static func save(_ searches: [SearchRequest], in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(searches), forKey: key)
    }
}

/// An account found by its name.
struct SearchPerson: Decodable, Sendable {
    var avatarUrl: String?
    var bio: String?
    let id: String
    let twitchId: String?
    let username: String
    let displayName: String
    let karmaPoints: Int
}

/// A Twitch category. `id` is Twitch's identifier.
struct SearchGame: Decodable, Sendable {
    let id: String
    let name: String
    let clipCount: Int
}

enum SearchHit: Identifiable, Sendable {
    case clip(Clip)
    case person(SearchPerson)
    case game(SearchGame)
    case tag(ClipTag)

    var id: String {
        switch self {
        case .clip(let clip): "clip \(clip.id.path)"
        case .person(let person): "creator \(person.id)"
        case .game(let game): "category \(game.id)"
        case .tag(let tag): "tag \(tag.slug)"
        }
    }

    var kind: SearchRequest.Kind {
        switch self {
        case .clip: .clips
        case .person: .creators
        case .game: .categories
        case .tag: .tags
        }
    }
}

/// A word or name to search for, offered while typing.
struct Suggestion: Decodable, Sendable {
    let text: String
    /// "query", "game", "creator" or "tag".
    let type: String

    /// The words to search for: tag names come with a prefix like "Game: ".
    var words: String { type == "tag" ? text.withoutTagPrefix : text }

    var kind: String {
        switch type {
        case "game": "Category"
        case "creator": "Creator"
        case "tag": "Tag"
        default: "Search"
        }
    }
}

extension APIClient {
    /// A page of results. When everything is listed, the first page starts with a few creators,
    /// categories and tags, and the pages after it are clips.
    func search(
        _ request: SearchRequest, page: Int, total: @MainActor @Sendable (Int) -> Void = { _ in }
    ) async throws -> Page<SearchHit, Int> {
        /// The API sends null for some empty lists.
        struct Response: Decodable {
            struct Results: Decodable {
                let clips: [Clip]?
                let creators: [SearchPerson]?
                let twitchCategories: [SearchGame]?
                let games: [SearchGame]?
                let tags: [ClipTag]?
            }
            struct Meta: Decodable {
                let totalPages: Int
                let totalItems: Int?
            }

            let results: Results
            let meta: Meta
        }

        let type = request.shown
        var query = [
            request.scope.rawValue: request.words, "type": type.rawValue, "page": String(page), "limit": "20",
        ]
        if request.narrowsClips {
            if request.sort != .relevance { query["sort"] = request.sort.rawValue }
            query["date_from"] = request.age.seconds.map { Date.now.addingTimeInterval(-$0).formatted(.iso8601) }
            query["twitch_category_id"] = request.category?.id
            query["language"] = request.language.map { String($0.id.dropFirst("lang/".count)) }
        }
        let found: Response = try await get("search", query: query)
        if let count = found.meta.totalItems { await total(count) }
        let results = found.results
        let clips = (results.clips ?? []).map(SearchHit.clip)
        let creators = (results.creators ?? []).map(SearchHit.person)
        let categories = (results.twitchCategories ?? results.games ?? []).map(SearchHit.game)
        let tags = (results.tags ?? []).map(SearchHit.tag)
        let hits = switch type {
        case .all: page == 1 ? creators.prefix(5) + categories.prefix(5) + tags.prefix(5) + clips : clips
        case .clips: clips
        case .creators: creators
        case .categories: categories
        case .tags: tags
        }
        // The page count covers every kind together, so with everything listed the clips can run out first.
        let more = page < found.meta.totalPages && !(type == .all ? clips : hits).isEmpty
        return Page(items: hits, next: more ? page + 1 : nil)
    }

    func suggestions(for text: String) async throws -> [Suggestion] {
        struct Response: Decodable { let suggestions: [Suggestion]? }
        let found: Response = try await get("search/suggestions", query: ["q": text])
        var seen = Set<String>()
        return (found.suggestions ?? []).filter { seen.insert($0.words.lowercased()).inserted }
    }

    func trendingSearches() async throws -> [String] {
        struct Response: Decodable {
            struct Trending: Decodable { let query: String }

            let trendingSearches: [Trending]?
        }
        let found: Response = try await get("search/trending", query: ["days": "7", "limit": "10"])
        return (found.trendingSearches ?? []).map(\.query)
    }

    /// The signed-in account's latest searches. The API has no way to clear them.
    func searchHistory() async throws -> [String] {
        struct Response: Decodable {
            struct Past: Decodable { let query: String }

            let searchHistory: [Past]?
        }
        let found: Response = try await get("search/history", query: ["limit": "20"])
        var seen = Set<String>()
        return Array((found.searchHistory ?? []).map(\.query).filter { seen.insert($0).inserted }.prefix(10))
    }
}
