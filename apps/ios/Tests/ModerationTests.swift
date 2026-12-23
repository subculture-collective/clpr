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

    @Test func saysWhatWasReported() async throws {
        func report(_ type: String, _ subject: String) -> String {
            #"{"id": "\#(id.path)", "reportable_type": "\#(type)", "reportable_id": "\#(id.path)", "reason": "spam", "status": "pending", "created_at": "2026-12-01T12:00:00Z"\#(subject)}"#
        }
        let body = [
            report("comment", #", "subject": {"username": "al", "clip_title": "A clip", "comment": "Buy this", "is_removed": false}"#),
            report("comment", #", "subject": {"username": "al", "clip_title": "A clip", "comment": "[removed]", "is_removed": true}"#),
            report("clip", #", "subject": {"clip_title": "A clip", "is_removed": true}"#),
            report("user", #", "subject": {"username": "al", "is_removed": false}"#),
            report("clip", ""),
        ].joined(separator: ", ")
        let api = client([.init(status: 200, body: #"{"data": [\#(body)], "meta": {"page": 1, "total": 5, "total_pages": 1}}"#)])
        #expect(try await api.reports(status: nil, type: nil, page: 1).page.items.map(\.about) == [
            "Buy this", "This comment was already removed.", "A clip (already removed)", "al", "This clip no longer exists.",
        ])
    }

    /// The audit log is the one answer with camelCase names.
    @Test func readsTheAuditLog() async throws {
        let body = #"{"logs": [{"id": "\#(id.path)", "action": "ban_user", "entityType": "comment_suspension", "actor": {"id": "\#(id.path)", "username": "mod"}, "target": {"id": "\#(id.path)", "username": ""}, "reason": "Spam", "createdAt": "2026-12-01T12:00:00Z"}, {"id": "\#(clip.path)", "action": "ban_user", "entityType": "user", "actor": {"id": "\#(id.path)", "username": "mod"}, "target": {"id": "\#(id.path)", "username": "al"}, "createdAt": "2026-12-01T12:00:00Z"}], "total": 51, "limit": 50, "offset": 0}"#
        let page = try await client([.init(status: 200, body: body)])
            .auditLog(action: .banUser, period: .all, search: "spam", about: id, offset: 0)
        #expect(page.next == 50)
        #expect(page.items.first?.title == "User banned")
        #expect(page.items.first?.entityType == "comment_suspension")
        #expect(page.items.first?.detail.hasPrefix("By mod · Comment Suspension · ") == true)
        #expect(page.items.last?.detail.hasPrefix("By mod · About al · ") == true)
        let query = try #require(StubURLProtocol.lastURL?.query())
        #expect(query.contains("action=ban_user") && query.contains("target=\(id.path)") && !query.contains("startDate"))
    }

    /// Other names may contain this one, so the person can be on any page.
    @Test func findsAPersonOnALaterPage() async throws {
        func page(_ number: Int, _ id: UUID) -> StubURLProtocol.Response {
            .init(status: 200, body: #"{"users": [{"id": "\#(id.path)", "username": "al", "display_name": "Al", "role": "user", "karma_points": 0, "is_banned": false, "created_at": "2026-12-01T12:00:00Z"}], "total": 101, "page": \#(number), "per_page": 100}"#)
        }
        let found = try await client([page(1, clip), page(2, id)]).person(id, username: "al")
        #expect(found.id == id)
        #expect(StubURLProtocol.lastURL?.query()?.contains("page=2") == true)
        await #expect(throws: APIError.server(status: 404, message: nil)) {
            try await client([page(2, clip)]).person(id, username: "al")
        }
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

    @Test func keepsAnAdminsScriptFilters() async throws {
        let script = #"{"id": "\#(id.path)", "name": "Picks", "sort": "top", "timeframe": "week", "clip_limit": 10, "visibility": "public", "is_active": true, "schedule": "hourly", "strategy": "sleeper_hits", "game_id": "509658", "exclude_tags": ["spoiler"], "min_view_count": 5, "exclude_nsfw": false, "top_10k_streamers": true, "retention_days": 30}"#
        let api = client([.init(status: 200, body: #"{"data": [\#(script)]}"#), .init(status: 200, body: "{}")])
        let found = try #require(try await api.smartPlaylists(.platform).first)
        #expect(found.filters.top10KStreamers && !found.filters.excludeNsfw && found.filters.minViewCount == 5)
        var filters = found.filters
        filters.excludeTags = []
        try await api.updateSmartPlaylist(id, ScriptBody(rules: found.rules, filters: filters), .platform)
        let sent = try #require(StubURLProtocol.requests.last)
        #expect(sent.route == "PUT admin/playlist-scripts/\(id.path)")
        let body = try #require(JSONSerialization.jsonObject(with: Data(sent.body.utf8)) as? [String: Any])
        #expect(body["top_10k_streamers"] as? Bool == true)
        #expect(body["strategy"] as? String == "sleeper_hits")
        #expect(body["schedule"] as? String == "hourly")
        #expect((body["exclude_tags"] as? [String])?.isEmpty == true)
        // An empty text would be kept, and then match no clips.
        #expect(body["tag"] == nil && body["language"] == nil && body["seed_clip_id"] == nil)
    }

    @Test func readsEveryPageOfACollection() async throws {
        let clip = #"{"id": "\#(self.clip.path)", "twitch_clip_id": "a", "twitch_clip_url": "https://clips.twitch.tv/a", "title": "One", "creator_name": "c", "broadcaster_name": "b", "view_count": 1, "vote_score": 0, "created_at": "2026-12-01T12:00:00Z", "is_nsfw": false}"#
        let api = client([
            .init(status: 200, body: #"{"clips": [\#(clip)], "has_more": true}"#),
            .init(status: 200, body: #"{"clips": null, "has_more": false}"#),
        ])
        #expect(try await api.curatedClips(of: id).count == 1)
        #expect(StubURLProtocol.requests.count == 2)
        #expect(StubURLProtocol.lastURL?.query() == "limit=100&offset=100")
    }

    @Test func readsSubmissionsFromAnywhere() async throws {
        func submission(_ url: String, _ type: String, _ platform: String) -> String {
            #"{"id": "\#(UUID().path)", "twitch_clip_id": "a", "twitch_clip_url": "\#(url)", "is_nsfw": false, "view_count": 0, "created_at": "2026-12-01T12:00:00Z", "source_type": "\#(type)", "source_platform": "\#(platform)"}"#
        }
        let body = [
            submission("https://clips.twitch.tv/a", "twitch", "twitch"),
            submission("https://youtu.be/b", "external", "youtube"), submission("", "upload", ""),
        ].joined(separator: ", ")
        let api = client([.init(status: 200, body: #"{"data": [\#(body)], "meta": {"page": 1, "total": 3, "total_pages": 1}}"#)])
        let clips = try await api.pendingSubmissions(page: 1).page.items.map(\.clip)
        #expect(clips.map(\.origin) == ["Twitch", "YouTube", nil])
        #expect(clips.map(\.player) == [.twitch("a"), .elsewhere, .elsewhere])
        #expect(clips.map { $0.twitchClipUrl == nil } == [false, false, true])
    }

    @Test func namesASlugAndReadsAFailedWebhook() throws {
        #expect(TopicSplit.slug(for: "  Speed runs & Co.! ") == "speed-runs-co")
        let body = #"{"id": "\#(id.path)", "event_type": "clip.submitted", "payload": "{\"a\":1}", "error_message": "timeout", "attempt_count": 3, "moved_to_dlq_at": "2026-12-01T12:00:00Z", "replayed_at": "2026-12-02T12:00:00Z", "replay_successful": false}"#
        let failure = try JSONDecoder.clpr.decode(WebhookFailure.self, from: Data(body.utf8))
        #expect(failure.state == "Replay failed")
        #expect(failure.readablePayload.contains("\n"))
    }

    private func client(_ responses: [StubURLProtocol.Response]) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        StubURLProtocol.install(responses, in: configuration)
        return APIClient(baseURL: URL(string: "https://clpr.test/api/v1")!, session: URLSession(configuration: configuration))
    }
} }
