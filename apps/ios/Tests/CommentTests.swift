import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite @MainActor struct CommentTests {
    private let clip = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private let top = UUID(uuidString: "00000000-0000-4000-8000-0000000000C1")!
    private let reply = UUID(uuidString: "00000000-0000-4000-8000-0000000000C2")!

    private func json(_ id: UUID, replies: String = "", count: Int = 0) -> String {
        """
        {"id": "\(id.path)", "user_id": "00000000-0000-4000-8000-000000000008", "content": "Hello", \
        "vote_score": 2, "is_edited": false, "is_removed": false, "created_at": "2026-12-23T04:43:16.7Z", \
        "author_username": "friend", "author_display_name": "Friend", "author_avatar_url": null, \
        "reply_count": \(count), "replies": [\(replies)]}
        """
    }

    private var page: String {
        #"{"comments": [\#(json(top, replies: json(reply), count: 3))], "has_more": true, "next_cursor": 1}"#
    }

    private func model(_ responses: [StubURLProtocol.Response]) async -> CommentsModel {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        let api = APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
        let model = CommentsModel(clipID: clip, api: api)
        await model.list.reload()
        return model
    }

    @Test func loadsThreadsAndTheirMissingReplies() async throws {
        let model = await model([
            .init(status: 200, body: page),
            .init(route: "GET comments/\(top.path)/replies", status: 200, body: #"{"replies": [], "has_more": false}"#),
        ])
        #expect(StubURLProtocol.lastURL?.query() == "cursor=0&include_replies=true&limit=20&sort=best")
        #expect(model.list.next == 1)
        let comment = try #require(model.list.items.first)
        #expect(CommentLine.lines(comment, collapsed: []).map(\.id) == [top.path, reply.path, "more-\(top.path)"])
        #expect(CommentLine.lines(comment, collapsed: [top]).map(\.id) == [top.path, "collapsed-\(top.path)"])
        try await model.loadReplies(to: comment)
        #expect(StubURLProtocol.lastURL?.query() == "cursor=1&limit=50")
        #expect(model.list.items.first?.missingReplies == 0)
    }

    @Test func opensDeepThreadsOnTheirOwn() throws {
        var comment = try decode(json(UUID()))
        for _ in 0..<4 {
            var parent = try decode(json(UUID(), count: 1))
            parent.replies = [comment]
            comment = parent
        }
        let lines = CommentLine.lines(comment, collapsed: [])
        #expect(lines.count == 5)
        guard case .thread(_, depth: CommentLine.indentLimit) = lines.last else { Issue.record("no thread line"); return }
    }

    @Test func votesAtOnceAndTakesItBackOnFailure() async throws {
        let model = await model([
            .init(status: 200, body: page),
            .init(route: "POST comments/\(reply.path)/vote", status: 200, body: "{}"),
            .init(route: "POST comments/\(reply.path)/vote", status: 500, body: "{}"),
        ])
        try await model.vote(reply, 1)
        #expect(StubURLProtocol.requests.last?.body == #"{"vote":1}"#)
        #expect(model.list.items.find(reply)?.voteScore == 3)
        await #expect(throws: APIError.self) { try await model.vote(reply, -1) }
        #expect(model.list.items.find(reply)?.voteScore == 3)
        #expect(model.list.items.find(reply)?.userVote == 1)
    }

    @Test func addsAReplyUnderItsComment() async throws {
        let posted = UUID()
        let model = await model([
            .init(status: 200, body: page),
            .init(route: "POST clips/\(clip.path)/comments", status: 201, body: json(posted)),
        ])
        try await model.post("Hello", replyingTo: reply)
        let sent = try #require(StubURLProtocol.requests.last?.body)
        #expect(sent.contains(#""parent_comment_id":"\#(reply.path)""#))
        #expect(model.list.items.find(reply)?.children.map(\.id) == [posted])
        #expect(model.list.items.depth(of: posted) == 2)
    }

    @Test func sendsAReport() async throws {
        let model = await model([.init(status: 201, body: "{}")])
        try await model.api.report(.init(kind: .comment, id: top), reason: .nsfw, details: "")
        let body = try #require(StubURLProtocol.requests.last?.body)
        #expect(try JSONDecoder().decode([String: String].self, from: Data(body.utf8))
            == ["reportable_type": "comment", "reportable_id": top.path, "reason": "nsfw"])
    }

    @Test func readsAnEmptyBlockList() async throws {
        let model = await model([.init(status: 200, body: #"{"data": null, "pagination": {"total": 0}}"#)])
        let found = try await model.api.blockedUsers(offset: 0)
        #expect(found.items.isEmpty && found.next == nil)
    }

    @Test func formatsMarkdown() throws {
        let blocks = MarkdownBlock.parse("""
        # Title
        Some **bold** text with https://clpr.tv/a and [bad](javascript:alert(1)).

        > Quoted

        - one
        - two

        1. first
        """)
        #expect(blocks.map { String($0.text.characters) }
            == ["Title", "Some bold text with https://clpr.tv/a and bad.", "Quoted", "one", "two", "first"])
        #expect(blocks.map(\.marker) == [nil, nil, nil, "•", "•", "1."])
        #expect(blocks[0].isHeading && blocks[2].isQuote)
        #expect(blocks[1].text.runs.compactMap(\.link).map(\.absoluteString) == ["https://clpr.tv/a"])
    }

    private func decode(_ text: String) throws -> CLPR.Comment {
        try JSONDecoder.clpr.decode(CLPR.Comment.self, from: Data(text.utf8))
    }
} }
