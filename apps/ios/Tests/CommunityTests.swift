import Foundation
import Testing
@testable import CLPR

extension StubbedTests {
@MainActor struct CommunityTests {
    @Test func formatsWhatIsSelected() {
        #expect(MarkdownFormat.bold.apply(to: "a word here", selection: 2..<6) == ("a **word** here", 4..<8))
        #expect(MarkdownFormat.italic.apply(to: "", selection: 0..<0) == ("**", 1..<1))
        #expect(MarkdownFormat.link.apply(to: "see this", selection: 4..<8) == ("see [this](https://)", 11..<19))
        #expect(MarkdownFormat.quote.apply(to: "one\ntwo", selection: 5..<5) == ("one\n> two", 7..<7))
    }

    @Test func keepsADraftForTheClipAndOneForEachReply() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let clip = UUID()
        let comment = UUID()
        let model = CommentsModel(clipID: clip, api: client([]), defaults: defaults)
        model.keep("For the clip", replyingTo: nil)
        model.keep("For a reply", replyingTo: comment)

        let again = CommentsModel(clipID: clip, api: client([]), defaults: defaults)
        #expect(again.draft(replyingTo: nil) == "For the clip")
        #expect(again.draft(replyingTo: comment) == "For a reply")
        #expect(CommentsModel(clipID: UUID(), api: client([]), defaults: defaults).draft(replyingTo: nil) == "")
        again.keep("", replyingTo: nil)
        #expect(model.draft(replyingTo: nil) == "")
    }

    @Test func savesTheQueueAsAsked() async throws {
        let api = client([.init(status: 201, body: #"{"data": {"id": "00000000-0000-4000-8000-000000000002", "title": "Night"}}"#)], signedIn: true)
        _ = try await api.savePlaylist(fromQueue: QueuePlaylist(title: "Night", description: "For later", onlyUnplayed: true))
        #expect(StubURLProtocol.requests.map(\.route) == ["POST queue/convert-to-playlist"])
        let body = try #require(StubURLProtocol.requests.last?.body)
        #expect(body.contains(#""only_unplayed":true"#))
        #expect(body.contains(#""clear_queue":false"#))
        #expect(body.contains(#""description":"For later""#))
    }

    private func client(_ responses: [StubURLProtocol.Response], signedIn: Bool = false) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        let account = Account(id: UUID(), username: "viewer", displayName: "Viewer", role: "user", accountType: nil)
        let saved = signedIn
            ? SavedSession(accessToken: "a", refreshToken: "r", expiresAt: .now + 900, account: account) : nil
        return APIClient(
            baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration),
            store: MemoryStore(saved)
        )
    }
}
}
