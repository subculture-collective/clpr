import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite @MainActor struct LibraryTests {
    private let clip = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!

    @Test func sendsVotesAndSavedClips() async throws {
        let api = client([
            .init(route: "POST clips/\(clip.path)/vote", status: 200, body: #"{"data": {"vote_score": 4, "user_vote": 1}}"#),
            .init(route: "POST clips/\(clip.path)/vote", status: 200, body: #"{"data": {"vote_score": 3, "user_vote": null}}"#),
            .init(status: 200, body: "{}"),
        ])
        #expect(try await api.vote(1, on: clip).userVote == 1)
        #expect(try await api.vote(0, on: clip).userVote == nil)
        try await api.save(clip, true)
        try await api.save(clip, false)
        #expect(StubURLProtocol.requests.map { "\($0.route) \($0.body)" } == [
            #"POST clips/\#(clip.path)/vote {"vote":1}"#, #"POST clips/\#(clip.path)/vote {"vote":0}"#,
            "POST clips/\(clip.path)/favorite ", "DELETE clips/\(clip.path)/favorite ",
        ])
    }

    @Test func readsAQueueWithoutClipsThatAreGone() async throws {
        let detail = try fixture("clip-detail")
        let stored = try #require(JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any])["data"]!
        let body = try JSONSerialization.data(withJSONObject: ["data": ["items": [
            ["id": UUID().uuidString, "clip": stored], ["id": UUID().uuidString],
        ]]])
        #expect(try await client([.init(status: 200, body: String(decoding: body, as: UTF8.self))]).queue().map(\.clip.id) == [clip])
        #expect(try await client([.init(status: 200, body: #"{"data": {"items": null, "total": 0}}"#)]).queue().isEmpty)
    }

    /// Playing and reordering need every clip, however many pages they fill.
    @Test func loadsAllClipsOfAPlaylist() async throws {
        let last = try fixture("playlist-populated")
        let first = last.replacingOccurrences(of: #""has_next": false"#, with: #""has_next": true"#)
        let playlist = try await client([.init(status: 200, body: first), .init(status: 200, body: last)]).playlist(UUID())
        #expect(playlist.clips?.count == 2)
        #expect(playlist.visibility == .public)
        #expect(playlist.currentUserPermission == nil)
        #expect(StubURLProtocol.requests.count == 2)
        #expect(try await client([.init(status: 200, body: fixture("playlist-empty"))]).playlist(UUID()).clips?.isEmpty != false)
    }

    @Test func leavesOutAnEmptyCoverLink() async throws {
        let api = client([.init(status: 200, body: #"{"data": {"id": "\#(clip.path)", "title": "Mine"}}"#)])
        let made = try await api.createPlaylist(PlaylistDraft(title: " Mine ", description: "Good ones"))
        #expect(made.title == "Mine")
        let sent = try #require(StubURLProtocol.requests.last?.body)
        #expect(try JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: String]
            == ["title": "Mine", "description": "Good ones", "visibility": "private"])
    }

    /// The API keeps what a change leaves out, so everything is sent.
    @Test func sendsEveryRuleOfASmartPlaylist() async throws {
        let found = #"{"id": "\#(clip.path)", "name": "Weekly best", "sort": "top", "timeframe": "week", "clip_limit": 10, "visibility": "private", "is_active": true, "schedule": "weekly", "retention_days": 30, "tags_logic": "and"}"#
        let api = client([
            .init(status: 200, body: #"{"data": [\#(found)]}"#), .init(status: 200, body: "{}"),
            .init(status: 200, body: #"{"data": null}"#),
        ])
        let smart = try await api.smartPlaylist(clip)
        #expect(smart.summary == "Top · the last week · 10 clips")
        try await api.updateSmartPlaylist(clip, smart.rules)
        let sent = try #require(StubURLProtocol.requests.last)
        #expect(sent.route == "PUT playlist-scripts/\(clip.path)")
        let body = try #require(JSONSerialization.jsonObject(with: Data(sent.body.utf8)) as? NSDictionary)
        #expect(body == [
            "name": "Weekly best", "description": "", "sort": "top", "timeframe": "week", "clip_limit": 10,
            "visibility": "private", "is_active": true, "schedule": "weekly", "retention_days": 30, "title_template": "",
        ] as NSDictionary)
        #expect(try await api.smartPlaylists().isEmpty)
    }

    @Test func checksAMessageBeforeSendingIt() {
        var message = ContactForm.Message(email: "someone@example.com", subject: "Hi", message: "  Too short ")
        #expect(!message.isComplete)
        message.subject = "Hello"
        #expect(!message.isComplete)
        message.message = "  Long enough.  "
        #expect(message.isComplete)
        #expect(message.trimmed.message == "Long enough.")
    }

    @Test func readsHistory() async throws {
        let entry = #"{"id": "\#(clip.path)", "progress_percent": 16.6, "completed": false, "watched_at": "2026-11-16T12:00:00Z", "clip": \#(try clipJSON())}"#
        // The second entry's clip is gone.
        let page = #"{"history": [\#(entry), {"id": "\#(clip.path)", "progress_percent": 5, "completed": false, "watched_at": "2026-11-16T12:00:00Z"}], "has_more": true}"#
        let api = client([.init(status: 200, body: page), .init(status: 200, body: #"{"history": [], "has_more": false}"#)])
        let found = try await api.history(.unfinished, from: 0)
        #expect(found.items.map(\.progress) == ["16 percent watched"])
        #expect(try await api.history(.unfinished, from: #require(found.next)).next == nil)
        #expect(StubURLProtocol.lastURL?.query() == "filter=in-progress&limit=50&offset=50")
    }

    private func clipJSON() throws -> String {
        let detail = try #require(JSONSerialization.jsonObject(with: Data(fixture("clip-detail").utf8)) as? [String: Any])
        return String(decoding: try JSONSerialization.data(withJSONObject: detail["data"]!), as: UTF8.self)
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
