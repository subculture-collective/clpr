import Foundation
import Testing
@testable import CLPR

@Suite(.serialized)
struct APIClientTests {
    @Test func decodesTheSharedClipFixture() async throws {
        let page = try await client(200, fixture("clips-populated")).clips(page: 1)
        let clip = try #require(page.items.first)
        #expect(clip.title == "Native contract fixture")
        #expect(clip.broadcasterName == "Fixture channel")
        #expect(clip.gameName == "Fixture category")
        #expect(clip.viewCount == 42)
        #expect(clip.duration == nil)
        #expect(clip.thumbnailUrl == nil)
        #expect(abs(clip.createdAt.timeIntervalSince1970 - 1_794_830_400.123) < 0.001)
        #expect(page.next == nil)
    }

    @Test func decodesTheSharedDetailFixture() async throws {
        let clip = try await client(200, fixture("clip-detail")).clip(id: UUID())
        #expect(clip.twitchClipId == "CLPRNativeFixture")
        #expect(clip.twitchClipUrl.absoluteString == "https://clips.twitch.tv/CLPRNativeFixture")
        #expect(clip.creatorName == "Fixture creator")
    }

    @Test func reportsARemovedClip() async throws {
        await #expect(throws: APIError.server(status: 404, message: "Clip not found or has been removed")) {
            try await client(404, fixture("clip-removed")).clip(id: UUID())
        }
    }

    @Test func decodesTheSharedSearchFixtures() async throws {
        let search = ClipSearch(text: "fixture", scope: .everything)!
        let page = try await client(200, fixture("search-populated")).search(search, page: 1)
        #expect(page.items.first?.transcriptSnippet == "A \u{E000}fixture\u{E001} phrase")
        #expect(page.next == nil)
        #expect(try await client(200, fixture("search-empty")).search(search, page: 1).items.isEmpty)
    }

    @Test func decodesTheSharedDiscoveryFixtures() async throws {
        #expect(try await client(200, fixture("clips-populated")).clips(page: 1).items.first?.broadcasterId == "fixture-channel")
        let creators = try await client(200, fixture("creators-populated")).creators()
        #expect(creators.map(\.rail) == [.trending])
        #expect(creators.first?.creator.collection == .init(title: "Fixture channel", source: .creator(id: "fixture-channel")))
        let categories = try await client(200, fixture("categories-populated")).categories(page: 1)
        #expect(categories.next == nil)
        #expect(categories.items.first?.collection.source == .category(id: "fixture-category"))
        let topics = try await client(200, fixture("topics-populated")).topics()
        #expect(topics.first?.description == "Clips about fixtures")
        let clips = try await client(200, fixture("topic-clips")).clips(in: .topic(slug: "fixture-topic"), page: 1)
        #expect(clips.items.count == 1)
        #expect(clips.next == nil)
        #expect(try await client(200, fixture("clip-topics")).topics(ofClip: UUID()).first?.topicSlug == "fixture-topic")
    }

    @Test func readsPlaylists() async throws {
        // The shared pack has one playlist; the list wraps the same fields in an array.
        let detail = try JSONSerialization.jsonObject(with: Data(fixture("playlist-populated").utf8)) as! [String: Any]
        var item = detail["data"] as! [String: Any]
        item["preview_clips"] = [
            ["twitch_clip_url": "", "is_nsfw": true, "thumbnail_url": "https://clpr.test/mature.jpg"],
            ["twitch_clip_url": "", "is_nsfw": false, "thumbnail_url": "https://clpr.test/first.jpg"],
        ]
        let list = try JSONSerialization.data(withJSONObject: ["data": [item], "meta": ["has_next": true]])
        let page = try await client(200, String(decoding: list, as: UTF8.self)).playlists(page: 1)
        #expect(page.next == 2)
        let playlist = try #require(page.items.first)
        #expect(playlist.image?.lastPathComponent == "first.jpg")

        let source = playlist.collection.source
        #expect(try await client(200, fixture("playlist-populated")).clips(in: source, page: 1).items.count == 1)
        #expect(StubURLProtocol.lastURL?.path == "/api/v1/playlists/00000000-0000-4000-8000-000000000002")
        #expect(try await client(200, fixture("playlist-empty")).clips(in: source, page: 1).items.isEmpty)
        let hidden = await #expect(throws: APIError.self) {
            try await client(404, fixture("playlist-private-or-missing")).clips(in: source, page: 1)
        }
        #expect(hidden?.isMissing == true)
    }

    @Test func reportsAClipOnTheWebsite() {
        let id = UUID(uuidString: "00000000-0000-4000-8000-00000000000A")!
        #expect(Website.report(clip: id).absoluteString == "https://clpr.tv/contact?clip=00000000-0000-4000-8000-00000000000a")
    }

    @Test func readsEmptyDiscoveryLists() async throws {
        #expect(try await client(200, fixture("creators-empty")).creators().isEmpty)
        #expect(try await client(200, fixture("categories-empty")).categories(page: 1).items.isEmpty)
        #expect(try await client(200, fixture("clip-topics-empty")).topics(ofClip: UUID()).isEmpty)
        let countdowns = try await client(200, fixture("countdowns-empty")).countdowns(before: nil)
        #expect(countdowns.items.isEmpty && countdowns.next == nil)
    }

    @Test func pagesCountdownsByDay() async throws {
        let page = try await client(200, fixture("countdowns-populated")).countdowns(before: nil)
        #expect(page.next == "2026-11-15")
        let edition = try #require(page.items.first)
        #expect(edition.title == "Top 10: Overall")
        #expect(edition.day.contains("16"))
        #expect(edition.clips.first?.position == 2)
        #expect(try await client(200, fixture("countdown-detail")).countdown(edition) == edition)
        let missing = await #expect(throws: APIError.self) {
            try await client(404, fixture("countdown-unavailable")).countdown(edition)
        }
        #expect(missing?.isMissing == true)
    }

    @Test func requestsTheClipsOfEachCollection() async throws {
        let feed = try fixture("clips-empty")
        for (source, path, item) in [
            (ClipCollection.Source.creator(id: "7"), "/api/v1/clips", URLQueryItem(name: "broadcaster_id", value: "7")),
            (.category(id: "9"), "/api/v1/clips", URLQueryItem(name: "twitch_category_id", value: "9")),
        ] {
            _ = try await client(200, feed).clips(in: source, page: 3)
            let url = try #require(StubURLProtocol.lastURL.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
            #expect(url.path == path)
            #expect(url.queryItems?.contains(item) == true)
            #expect(url.queryItems?.contains(URLQueryItem(name: "page", value: "3")) == true)
        }
        _ = try await client(200, fixture("topic-clips")).clips(in: .topic(slug: "irl-travel"), page: 1)
        #expect(StubURLProtocol.lastURL?.path == "/api/v1/categories/irl-travel/clips")
    }

    @Test func decodesAnEmptyFeed() async throws {
        #expect(try await client(200, fixture("clips-empty")).clips(page: 1).items.isEmpty)
    }

    @Test(arguments: ["2026-12-21T02:15:42Z", "2026-12-21T02:15:42.1Z", "2026-12-21T02:15:42.131947Z"])
    func decodesServerDates(text: String) throws {
        let date = try JSONDecoder.clpr.decode([Date].self, from: Data("[\"\(text)\"]".utf8))[0]
        #expect(Int(date.timeIntervalSince1970) == 1_797_819_342)
    }

    @Test func reportsBothErrorShapes() async throws {
        await #expect(throws: APIError.rateLimited(retryAfter: 60)) {
            try await client(429, fixture("search-rate-limited")).clips(page: 1)
        }
        await #expect(throws: APIError.server(
            status: 400, message: "Invalid submitted_by_user_id: must be a valid UUID"
        )) {
            try await client(400, fixture("clips-invalid-query")).clips(page: 1)
        }
    }

    @Test func reportsOfflineAndUnreadableResponses() async {
        await #expect(throws: APIError.offline) { try await client(0, "").clips(page: 1) }
        await #expect(throws: APIError.invalidResponse) { try await client(200, "<html>").clips(page: 1) }
        await #expect(throws: APIError.server(status: 502, message: nil)) {
            try await client(502, "<html>").clips(page: 1)
        }
    }

    private func client(_ status: Int, _ body: String) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install([.init(status: status, body: body)], in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }

    private func fixture(_ name: String) throws -> String {
        final class Token {}
        let url = try #require(Bundle(for: Token.self).url(forResource: name, withExtension: "json"))
        return try String(contentsOf: url, encoding: .utf8)
    }
}
