import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite struct FeedTests {
    @Test func asksTheFeedByCursor() async throws {
        let api = client((200, try feedFixture(more: true)))
        let page = try await api.feed(FeedChoice(), after: nil)
        #expect(page.items.first?.title == "Native contract fixture")
        #expect(page.next == "next-page")
        #expect(sent() == "feeds/clips?limit=20&sort=trending&timeframe=day")
        _ = try await api.feed(FeedChoice(sort: .new), after: "next-page")
        #expect(sent() == "feeds/clips?cursor=next-page&limit=20&sort=new")
    }

    @Test func filtersByOneTagThroughTheFeed() async throws {
        var choice = FeedChoice(sort: .rising)
        choice.category = .init(id: "509658", name: "Just Chatting")
        choice.length = FeedChoice.lengths[0]
        _ = try await client((200, try feedFixture())).feed(choice, after: nil)
        #expect(sent() == "feeds/clips?limit=20&sort=rising&tag=duration/short&twitch_category_id=509658")
    }

    @Test func asksTheClipListForSeveralTags() async throws {
        var choice = FeedChoice(sort: .popular)
        choice.tag = .init(id: "community/funny", name: "Funny")
        choice.length = FeedChoice.lengths[0]
        choice.language = .init(id: "lang/en", name: "English")
        let page = try await client((200, try fixture("clips-populated"))).feed(choice, after: "2")
        #expect(page.next == nil)
        #expect(sent() == "clips?exclude_tags=duration/medium,duration/long&language=en&limit=20&page=2&sort=popular&tag=community/funny")
    }

    @Test func startsAgainWhenTheRankingWasRebuilt() async throws {
        let api = client(
            (409, #"{"code": "RANKING_REFRESH_REQUIRED", "error": "Refresh the feed to continue"}"#),
            (200, try feedFixture())
        )
        #expect(try await api.feed(FeedChoice(), after: "old").items.count == 1)
        #expect(sent() == "feeds/clips?limit=20&sort=trending&timeframe=day")
    }

    @Test func leavesOutMatureClipsWhenAsked() async throws {
        let mature = try feedFixture().replacingOccurrences(of: #""is_nsfw": false"#, with: #""is_nsfw": true"#)
        #expect(try await client((200, mature)).feed(FeedChoice(hidesMature: true), after: nil).items.isEmpty)
        #expect(try await client((200, mature)).feed(FeedChoice(), after: nil).items.count == 1)
    }

    @Test func keepsTheChoiceAndNamesItsFilters() {
        let defaults = UserDefaults(suiteName: "feed-tests")!
        defaults.removePersistentDomain(forName: "feed-tests")
        #expect(FeedChoice.saved(in: defaults) == FeedChoice())
        var choice = FeedChoice(sort: .top, timeframe: .month, hidesMature: true)
        choice.category = .init(id: "1", name: "IRL")
        choice.save(in: defaults)
        #expect(FeedChoice.saved(in: defaults) == choice)
        #expect(choice.sortSummary == "Top rated · Past month")
        #expect(choice.filterNames == ["IRL", "No mature clips"])
        choice.remove("IRL")
        #expect(choice.filterNames == ["No mature clips"])
        choice.clearFilters()
        #expect(choice.filterNames.isEmpty)
    }

    @Test func pagesFollowedClips() async throws {
        let body = #"{"success": true, "data": null, "pagination": {"page": 1, "limit": 20, "total": 30, "total_pages": 2}}"#
        let page = try await client((200, body)).followingFeed(page: 1)
        #expect(page.items.isEmpty && page.next == 2)
        #expect(sent() == "feeds/following?limit=20&page=1")
    }

    @Test func namesTagsAsPeopleReadThem() async throws {
        let body = #"""
        {"tags": [
            {"id": "00000000-0000-4000-8000-000000000001", "name": "Game: IRL", "slug": "game/irl", "lane": "category"},
            {"id": "00000000-0000-4000-8000-000000000002", "name": "irl", "slug": "community/irl"},
            {"id": "00000000-0000-4000-8000-000000000003", "name": "Language: English", "slug": "lang/en"},
            {"id": "00000000-0000-4000-8000-000000000004", "name": "Short", "slug": "duration/short", "display_name": "Short (0-30s)"}
        ]}
        """#
        let id = UUID()
        let configuration = URLSessionConfiguration.ephemeral
        let route = "GET clips/\(id.uuidString.lowercased())/tags"
        StubURLProtocol.install([.init(route: route, status: 200, body: body)], in: configuration)
        let api = APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
        let tags = try await api.tags(ofClip: id)
        #expect(tags.map(\.label) == ["IRL"])
        let all = try await client((200, body)).popularTags()
        #expect(all.map(\.label) == ["IRL", "irl", "English", "Short (0-30s)"])
    }

    @Test func findsACategoryTheAPICannotLookUp() async throws {
        let list = try fixture("categories-populated")
        let game = #"""
        {"game": {"id": "00000000-0000-4000-8000-000000000002", "twitch_game_id": "fixture-category",
        "clip_count": 3, "follower_count": 1, "is_following": true}}
        """#
        let api = client((404, #"{"error": "Game not found"}"#), (200, list), (200, game))
        #expect(try await api.category(twitchID: "fixture-category")?.isFollowing == true)
        #expect(sent() == "games/00000000-0000-4000-8000-000000000002")
        let unknown = client((404, #"{"error": "Game not found"}"#), (200, list))
        #expect(try await unknown.category(twitchID: "other") == nil)
    }

    @Test func readsCollections() async throws {
        #expect(try await client((200, "null")).discoveryLists(offset: 0).items.isEmpty)
        let clips = try fixture("clips-populated")
            .replacingOccurrences(of: #""data""#, with: #""clips""#)
            .replacingOccurrences(of: #""meta""#, with: #""has_more": true, "unused""#)
        let page = try await client((200, clips)).clips(inList: UUID(), offset: 20)
        #expect(page.next == 21)
    }

    @Test func readsCreatorClipsAndLiveStatus() async throws {
        let body = #"{"success": true, "data": [], "meta": {"page": 1, "limit": 20, "total_items": 30, "total_pages": 2}}"#
        let page = try await client((200, body)).clips(byCreator: "7", sort: .popular, page: 1)
        #expect(page.next == 2)
        #expect(sent() == "broadcasters/7/clips?limit=20&page=1&sort=popular")
        let start = Date(timeIntervalSince1970: 0)
        let live = LiveStatus(isLive: true, streamTitle: nil, gameName: nil, viewerCount: 1, startedAt: start)
        #expect(live.summary(now: start + 3900) == "Live now · 1 viewer · 1 hr, 5 min")
    }

    /// The feed's answer, made from the shared clip list.
    private func feedFixture(more: Bool = false) throws -> String {
        try fixture("clips-populated")
            .replacingOccurrences(of: #""data""#, with: #""clips""#)
            .replacingOccurrences(of: #""meta""#, with: #""pagination""#)
            .replacingOccurrences(of: #""has_next": false"#, with: #""has_more": \#(more), "cursor": "next-page""#)
    }

    /// The last request, as "path?query".
    private func sent() -> String {
        guard let url = StubURLProtocol.lastURL else { return "" }
        return url.path(percentEncoded: false).replacingOccurrences(of: "/api/v1/", with: "")
            + (url.query(percentEncoded: false).map { $0.isEmpty ? "" : "?\($0)" } ?? "")
    }

    private func client(_ responses: (Int, String)...) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses.map { .init(status: $0.0, body: $0.1) }, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
