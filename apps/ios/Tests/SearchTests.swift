import Foundation
import Testing
@testable import CLPR

struct SearchTests {
    @Test(arguments: [
        ("say \u{E000}oh\u{E001} \u{E000}no\u{E001} now", "say oh no now", ["oh", "no"]),
        ("plain <b>text</b>", "plain <b>text</b>", []),
        ("cut \u{E000}off", "cut off", []),
        ("stray\u{E001} end", "stray end", []),
    ])
    func emphasizesMatches(snippet: String, text: String, matches: [String]) throws {
        let excerpt = try #require(Clip.sample(snippet: snippet).excerpt)
        #expect(String(excerpt.characters) == text)
        #expect(excerpt.runs.filter { $0.underlineStyle != nil }.map { String(excerpt[$0.range].characters) } == matches)
    }

    @Test func hasNoExcerptWithoutASnippet() {
        #expect(Clip.sample(snippet: nil).excerpt == nil)
        #expect(Clip.sample(snippet: "").excerpt == nil)
    }

    @Test func trimsTheWordsAndLimitsTheirLength() {
        #expect(SearchRequest(text: " \n").words.isEmpty)
        #expect(SearchRequest(text: "  oh no ").words == "oh no")
        #expect(SearchRequest(text: String(repeating: "a", count: 300)).words.count == 200)
    }

    @Test func keepsSavedSearches() {
        let defaults = UserDefaults(suiteName: "search-tests")!
        defaults.removePersistentDomain(forName: "search-tests")
        #expect(SearchRequest.saved(in: defaults).isEmpty)
        var search = SearchRequest(text: "oh no", sort: .popular, age: .week)
        search.category = .init(id: "1", name: "IRL")
        SearchRequest.save([search], in: defaults)
        #expect(SearchRequest.saved(in: defaults) == [search])
        #expect(search.summary == "Popular · Past week · IRL")
        // A name is kept without making it a different search.
        var named = search
        named.name = "Mine"
        SearchRequest.save([named], in: defaults)
        #expect(SearchRequest.saved(in: defaults) == [named])
        #expect(named.unnamed == search)
        search.remove("IRL")
        #expect(search.filterNames == ["Past week"])
        search.clearFilters()
        #expect(search.filterNames.isEmpty)
    }

    @Test func leavesTheTagPrefixOutOfASuggestion() {
        #expect(Suggestion(text: "Game: Moba", type: "tag").words == "Moba")
        #expect(Suggestion(text: "Game: Moba", type: "query").words == "Game: Moba")
    }
}

extension StubbedTests { @Suite struct FindingTests {
    @Test func searchesByTextOrSpokenPhrase() async throws {
        let api = client((200, try fixture("search-populated")))
        let page = try await api.search(SearchRequest(text: "fixture", scope: .said), page: 1)
        #expect(sent() == "search?limit=20&page=1&said=fixture&type=clips")
        #expect(page.next == nil)
        guard case .clip(let clip) = page.items.first else { Issue.record("No clip"); return }
        #expect(clip.transcriptSnippet == "A \u{E000}fixture\u{E001} phrase")
        let empty = client((200, try fixture("search-empty")))
        #expect(try await empty.search(SearchRequest(text: "fixture"), page: 1).items.isEmpty)
    }

    @Test func listsEveryKindThenPagesThroughTheClips() async throws {
        let body = try fixture("search-populated")
            .replacingOccurrences(of: #""total_pages": 1"#, with: #""total_pages": 2"#)
        let api = client((200, body))
        let first = try await api.search(SearchRequest(text: "fixture"), page: 1)
        #expect(first.items.map(\.kind) == [.categories, .tags, .clips])
        #expect(first.next == 2)
        let second = try await api.search(SearchRequest(text: "fixture"), page: 2)
        #expect(second.items.map(\.kind) == [.clips])
        #expect(second.next == nil)
        // Another kind has no clips to page through.
        #expect(try await api.search(SearchRequest(text: "fixture", type: .creators), page: 1).next == nil)
    }

    @Test func narrowsClipsOnly() async throws {
        var search = SearchRequest(text: "x", type: .clips, sort: .recent, age: .day)
        search.category = .init(id: "509658", name: "Just Chatting")
        search.language = .init(id: "lang/en", name: "English")
        let api = client((200, try fixture("search-empty")))
        _ = try await api.search(search, page: 1)
        let query = sent()
        #expect(query.hasPrefix("search?date_from="))
        #expect(query.hasSuffix("&language=en&limit=20&page=1&q=x&sort=recent&twitch_category_id=509658&type=clips"))
        search.type = .tags
        _ = try await api.search(search, page: 1)
        #expect(sent() == "search?limit=20&page=1&q=x&type=tags")
    }

    @Test func ranksOnlyThoseWithPoints() async throws {
        let body = #"""
        {"entries": [{"rank": 1, "username": "a", "display_name": "A", "score": 1,
         "user_rank": "Regular", "total_comments": 3, "total_votes_cast": 1, "total_clips_submitted": 0},
        {"rank": 2, "username": "b", "display_name": "B", "score": 0}]}
        """#
        let page = try await client((200, body)).ranking(.karma, page: 1)
        #expect(page.items.map(\.detail) == ["Regular · 1 uppie"])
        #expect(page.items.first?.activity == "3 comments · 1 vote")
        #expect(page.next == nil)
        #expect(sent() == "leaderboards/karma?limit=50&page=1")
        let none = #"{"success": true, "data": null}"#
        #expect(try await client((200, none)).ranking(.creators, page: 1).items.isEmpty)
    }

    @Test func addsLiveCreatorsAndTheDaysPlaylist() async throws {
        let playlist = #"{"id": "00000000-0000-4000-8000-000000000002", "title": "Today", "visibility": "public", "clip_count": 1}"#
        let api = client(routes: [
            "GET broadcasters/discover": (200, try fixture("creators-populated")),
            "GET broadcasters/live": (200, #"{"data": [{"broadcaster_id": "7", "user_login": "seven", "viewer_count": 2}]}"#),
            "GET playlists/today": (200, #"{"data": \#(playlist)}"#),
            "GET playlists/featured": (200, #"{"data": [\#(playlist)]}"#),
            "GET playlists/public": (200, #"{"data": [], "meta": {"has_next": false}}"#),
        ])
        let creators = try await api.creators()
        #expect(creators.map(\.heading) == ["Moving now", "Live right now"])
        #expect(creators.last?.liveDetail == "2 viewers")
        // A playlist is listed once, under its first heading.
        let playlists = try await api.playlistListings(page: 1)
        #expect(playlists.items.map(\.heading) == ["Playlist of the day"])
    }

    /// The path and query of the last request.
    private func sent() -> String {
        let url = StubURLProtocol.lastURL
        return "\(url?.path().replacingOccurrences(of: "/api/v1/", with: "") ?? "")?\(url?.query() ?? "")"
    }

    private func client(_ response: (Int, String)) -> APIClient {
        client([.init(status: response.0, body: response.1)])
    }

    private func client(routes: [String: (Int, String)]) -> APIClient {
        client(routes.map { .init(route: $0.key, status: $0.value.0, body: $0.value.1) })
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
