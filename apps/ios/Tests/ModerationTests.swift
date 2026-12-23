import Foundation
import Testing
@testable import CLPR

extension StubbedTests { @Suite @MainActor struct ModerationTests {
    private let clip = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private let id = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!

    @Test func readsTheReviewQueue() async throws {
        let body = #"{"data": [{"id": "\#(id.path)", "content_type": "comment", "content_id": "\#(id.path)", "reason": "toxicity", "priority": 80, "status": "pending", "report_count": 2, "auto_flagged": true, "confidence_score": 0.92, "content_url": "/clip/\#(clip.path)#comment-\#(id.path)", "created_at": "2026-12-01T12:00:00.123456Z"}]}"#
        let api = client([.init(status: 200, body: body), .init(status: 200, body: #"{"data": null}"#)])
        let item = try #require(try await api.queue(status: "pending", type: nil).first)
        #expect(item.badges == "Comment · Priority 80 · Auto-flagged (92%) · 2 reports")
        #expect(item.commentClipID == clip)
        #expect(try await api.queue(status: "approved", type: "clip").isEmpty)
        #expect(StubURLProtocol.requests.first?.url.query()?.contains("type=") == false)
        #expect(StubURLProtocol.lastURL?.query()?.contains("type=clip") == true)
        #expect(BulkResult(processed: 1, total: 3).message("approved")
            == "1 of 3 items approved. 2 skipped because they were no longer pending.")
    }

    /// The audit log is the one answer with camelCase names.
    @Test func readsTheAuditLog() async throws {
        let body = #"{"logs": [{"id": "\#(id.path)", "action": "ban_user", "entityType": "comment_suspension", "actor": {"id": "\#(id.path)", "username": "mod"}, "target": {"id": "\#(id.path)", "username": ""}, "reason": "Spam", "createdAt": "2026-12-01T12:00:00Z"}], "total": 51, "limit": 50, "offset": 0}"#
        let page = try await client([.init(status: 200, body: body)])
            .auditLog(action: .banUser, period: .all, search: "spam", about: id, offset: 0)
        #expect(page.next == 50)
        #expect(page.items.first?.title == "User banned")
        #expect(page.items.first?.entityType == "comment_suspension")
        #expect(page.items.first?.detail.hasPrefix("By mod · Comment Suspension · ") == true)
        let query = try #require(StubURLProtocol.lastURL?.query())
        #expect(query.contains("action=ban_user") && query.contains("target=\(id.path)") && !query.contains("startDate"))
    }

    @Test func changesAnAccount() async throws {
        let api = client([.init(status: 200, body: "{}")])
        try await api.suspendComments(of: id, "temporary", hours: 24, reason: "Repeated spam")
        try await api.unban(id)
        try await api.revokeModerator(id)
        let sent = StubURLProtocol.requests
        #expect(sent.map(\.route) == [
            "POST admin/users/\(id.path)/suspend-comments", "POST admin/users/\(id.path)/unban",
            "DELETE admin/moderators/\(id.path)",
        ])
        let body = try #require(JSONSerialization.jsonObject(with: Data(sent[0].body.utf8)) as? NSDictionary)
        #expect(body == ["suspension_type": "temporary", "reason": "Repeated spam", "duration_hours": 24])
        #expect(sent[2].body == #"{"reason":"Platform moderator access revoked"}"#)
    }

    @Test func saysWhenTheAccountCannot() {
        let refused = APIError.server(status: 403, message: "Forbidden", code: "FORBIDDEN")
        #expect(refused.title(for: "reports") == "Not allowed")
        #expect(refused.advice == "This account can't do that.")
        let needsCode = APIError.server(status: 403, message: nil, code: "MFA_REQUIRED")
        #expect(needsCode.advice == "Turn on two-factor sign-in on clpr.tv, then try again.")
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
