import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite struct CardTests {
    @Test func ordersATopicAndListsItsCategories() async throws {
        let api = client((200, try fixture("topic-clips")))
        _ = try await api.clips(inTopic: "fixture-topic", sort: .top, timeframe: .all, page: 2)
        #expect(sent() == "categories/fixture-topic/clips?limit=25&page=2&sort=top&timeframe=all")
        _ = try await api.clips(inTopic: "fixture-topic", sort: .new, timeframe: .week, page: 1)
        #expect(sent() == "categories/fixture-topic/clips?limit=25&page=1&sort=new")

        let none = client((200, #"{"games": null, "has_more": false}"#))
        #expect(try await none.categories(inTopic: "fixture-topic").isEmpty)
        #expect(sent() == "categories/fixture-topic/games?limit=10")
    }

    @Test func listsTheClipsOnePersonMade() async throws {
        let api = client((200, try fixture("clips-populated")))
        let page = try await api.clips(in: .clippedBy(id: "42"), page: 3)
        #expect(sent() == "creators/42/clips?limit=25&page=3")
        #expect(page.items.count == 1)
    }

    @Test func gathersACountdownsClipsFromTheLowestRankUp() async throws {
        let ranked = [(2, 1), (7, 2), (5, 3)].map { position, clip in
            #"{"position": \#(position), "clip_id": "00000000-0000-4000-8000-00000000000\#(clip)", "#
                + #""title": "Ranked", "broadcaster_name": "Channel"}"#
        }.joined(separator: ",")
        let detail = try fixture("clip-detail")
        let api = client([
            .init(route: "GET countdowns/2026-11-16/overall", status: 200, body: """
            {"data": {"edition_date": "2026-11-16", "series_slug": "overall", "series_name": "Overall", "size": 10, \
            "clips": [\(ranked)]}}
            """),
            .init(route: "GET clips/00000000-0000-4000-8000-000000000001", status: 200, body: detail),
            .init(route: "GET clips/00000000-0000-4000-8000-000000000002", status: 200, body: detail
                .replacingOccurrences(of: "8000-000000000001", with: "8000-000000000002")),
            .init(route: "GET clips/00000000-0000-4000-8000-000000000003", status: 404, body: "{}"),
        ])
        let edition = CountdownEdition(
            editionDate: "2026-11-16", seriesSlug: "overall", seriesName: "Overall", size: 10, clips: []
        )
        let clips = try await api.countdownClips(edition)
        #expect(clips.map { $0.id.uuidString.suffix(1) } == ["2", "1"])
    }

    @MainActor @Test func keepsWhatWasDoneToAClipAndAsksForItsRowsTagsOnce() async throws {
        let text = try fixture("clips-populated").replacingOccurrences(
            of: #""is_featured": false"#,
            with: #""is_featured": true, "watch_progress": {"progress_percent": 40, "completed": false}"#
        )
        let clip = try #require(try JSONDecoder.clpr.decode(ClipResponse.self, from: Data(text.utf8)).data.first)
        #expect(clip.isFeatured == true && clip.favoriteCount == 0 && clip.watchProgress?.progressPercent == 40)

        let session = Session(api: client([.init(
            route: "GET clips/\(clip.id.uuidString.lowercased())/tags", status: 200,
            body: #"{"tags": [{"id": "00000000-0000-4000-8000-000000000005", "name": "Funny", "slug": "funny"}]}"#
        )]))
        var voted = clip
        voted.voteScore = 4
        voted.userVote = 1
        session.keep(voted)
        #expect(session.current(clip).voteScore == 4 && session.current(clip).userVote == 1)
        // A vote from a list that doesn't say whether the clip is saved doesn't unsave it elsewhere.
        voted.isFavorited = nil
        session.keep(voted)
        var saved = clip
        saved.isFavorited = true
        #expect(session.current(saved).isFavorited == true)

        #expect(await session.tags(forRowOf: clip.id).map(\.label) == ["Funny"])
        #expect(await session.tags(forRowOf: clip.id).map(\.label) == ["Funny"])
        #expect(StubURLProtocol.requests.count == 1)
    }

    @Test func readsRankingsThatGiveOnlyATotal() async throws {
        let api = client((200, """
        {"data": [{"broadcaster_id": "42", "broadcaster_name": "Channel", "total_clips": 4, "total_comments": 1, \
        "follower_count": 2, "engagement_score": 9.5}], "meta": {"total": 1, "limit": 100, "offset": 0}}
        """))
        #expect(try await api.ranking(.creators, page: 1).items.map(\.name) == ["Channel"])
        #expect(try await api.standing(ofCreator: "42")?.rank == 1)
    }

    @Test func saysHowFarAWatchGotAndWhatItShowed() {
        var entry = WatchedClip(
            id: UUID(), clip: .sample(), progressPercent: 16.6, progressSeconds: 5, durationSeconds: 90,
            completed: false, watchedAt: .now
        )
        #expect(entry.progress == "0:05 of 1:30 · 16 percent watched")
        #expect(entry.detail.hasPrefix("Channel\n0:05 of 1:30 · 16 percent watched\nWatched "))
        entry.durationSeconds = 0
        #expect(entry.progress == "16 percent watched")
    }

    /// The last request, with its query in order of name.
    private func sent() -> String {
        guard let url = StubURLProtocol.lastURL.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        else { return "" }
        let query = (url.queryItems ?? []).map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&")
        return url.path.replacingOccurrences(of: "/api/v1/", with: "") + (query.isEmpty ? "" : "?\(query)")
    }

    private func client(_ responses: (Int, String)...) -> APIClient {
        client(responses.map { .init(status: $0.0, body: $0.1) })
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
