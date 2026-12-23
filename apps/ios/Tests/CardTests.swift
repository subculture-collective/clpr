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

    /// The last request, with its query in order of name.
    private func sent() -> String {
        guard let url = StubURLProtocol.lastURL.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        else { return "" }
        let query = (url.queryItems ?? []).map { "\($0.name)=\($0.value ?? "")" }.sorted().joined(separator: "&")
        return url.path.replacingOccurrences(of: "/api/v1/", with: "") + (query.isEmpty ? "" : "?\(query)")
    }

    private func client(_ responses: (Int, String)...) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses.map { .init(status: $0.0, body: $0.1) }, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
