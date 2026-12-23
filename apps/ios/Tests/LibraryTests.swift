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

    @Test func readsHistory() async throws {
        let entry = #"{"id": "\#(clip.path)", "progress_percent": 16.6, "completed": false, "watched_at": "2026-11-16T12:00:00Z", "clip": \#(try clipJSON())}"#
        let found = try await client([.init(status: 200, body: #"{"history": [\#(entry)], "total": 1}"#)]).history(.unfinished)
        #expect(found.first?.progress == "16 percent watched")
        #expect(StubURLProtocol.lastURL?.query() == "filter=in-progress&limit=100")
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
