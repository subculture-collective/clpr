import Foundation
import Testing
@testable import CLPR

@Suite(.serialized)
struct APIClientTests {
    @Test func decodesTheSharedClipFixture() async throws {
        let page = try await client(200, fixture("clips-populated")).clips(page: 1)
        let clip = try #require(page.data.first)
        #expect(clip.title == "Native contract fixture")
        #expect(clip.broadcasterName == "Fixture channel")
        #expect(clip.gameName == "Fixture category")
        #expect(clip.viewCount == 42)
        #expect(clip.duration == nil)
        #expect(clip.thumbnailUrl == nil)
        #expect(abs(clip.createdAt.timeIntervalSince1970 - 1_794_830_400.123) < 0.001)
        #expect(!page.meta.hasNext)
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
        #expect(page.data.first?.transcriptSnippet == "A \u{E000}fixture\u{E001} phrase")
        #expect(!page.meta.hasNext)
        #expect(try await client(200, fixture("search-empty")).search(search, page: 1).data.isEmpty)
    }

    @Test func decodesAnEmptyFeed() async throws {
        #expect(try await client(200, fixture("clips-empty")).clips(page: 1).data.isEmpty)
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
