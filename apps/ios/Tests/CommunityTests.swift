import Foundation
import Testing
@testable import CLPR

extension StubbedTests {
@MainActor struct CommunityTests {
    private let me = #"{"id": "00000000-0000-4000-8000-000000000009", "username": "viewer", "display_name": "Viewer", "role": "user"}"#
    private let tokens = TokenResponse(accessToken: "a", refreshToken: "r", expiresIn: 900)

    @Test func offersSetupOnceToSomeoneNew() async throws {
        let new = #"{"onboarding_completed": false}"#
        let api = client([.init(status: 200, body: me), .init(status: 200, body: new), .init(status: 200, body: me)])
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let session = Session(api: api, defaults: defaults)
        session.prompt = .init(purpose: nil, action: nil)
        try await session.signIn(with: tokens)
        #expect(session.offersOnboarding)

        session.offersOnboarding = false
        session.prompt = .init(purpose: nil, action: nil)
        try await session.signIn(with: tokens)
        #expect(!session.offersOnboarding)
        #expect(StubURLProtocol.requests.map(\.route) == ["GET auth/me", "GET recommendations/preferences", "GET auth/me"])
    }

    @Test func followsAndSavesThePicks() async throws {
        let api = client([.init(status: 200, body: "{}"), .init(status: 200, body: "{}")], signedIn: true)
        try await api.completeOnboarding(OnboardingPicks(followedCreators: ["71"], preferredTopics: ["esports"]))
        #expect(StubURLProtocol.requests.map(\.route) == ["POST broadcasters/71/follow", "POST recommendations/onboarding"])
        let body = try #require(StubURLProtocol.requests.last?.body)
        #expect(body.contains(#""followed_creators":["71"]"#))
        #expect(body.contains(#""preferred_topics":["esports"]"#))
    }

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
