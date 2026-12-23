package tv.clpr.app

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"

class ModerationTest {
    @Test
    fun readsTheReviewQueue() = runBlocking {
        val body = """{"data": [{"id": "a", "content_type": "comment", "content_id": "b", "reason": "toxicity",
            "priority": 80, "status": "pending", "report_count": 2, "auto_flagged": true, "confidence_score": 0.92,
            "content_url": "/clip/$CLIP#comment-b", "created_at": "2026-12-01T12:00:00.123456Z"}]}"""
        val api = StubApi(200 to body, 200 to """{"data": null}""")
        val item = api.client.flagged(ReviewStatus.Pending, FlaggedType.All).single()
        assertEquals("Comment · Priority 80 · Auto-flagged (92%) · 2 reports", item.badges)
        assertEquals(CLIP, item.commentClipId)
        assertEquals(emptyList<FlaggedItem>(), api.client.flagged(ReviewStatus.Approved, FlaggedType.Clip))
        assertNull(api.requests[0].queryParameter("type"))
        assertEquals("clip", api.requests[1].queryParameter("type"))
        assertEquals(
            "1 of 3 items approved. 2 skipped because they were no longer pending.",
            BulkResult(1, 3).message("approved"),
        )
    }

    /** The audit log is the one answer with camelCase names. */
    @Test
    fun readsTheAuditLog() = runBlocking {
        val api = StubApi(
            200 to """{"logs": [{"id": "a", "action": "ban_user", "entityType": "comment_suspension",
                "actor": {"id": "b", "username": "mod"}, "target": {"id": "c", "username": ""}, "reason": "Spam",
                "createdAt": "2026-12-01T12:00:00Z"}], "total": 51, "limit": 50, "offset": 0}""",
        )
        val page = api.client.auditLog(AuditAction.BanUser, AuditPeriod.All, "spam", "c", 0)
        assertEquals(50, page.next)
        assertEquals("User banned", page.items.single().title)
        assertEquals("By mod · Comment Suspension · today", page.items.single().detail("today"))
        val query = api.requests.single()
        assertEquals("ban_user", query.queryParameter("action"))
        assertEquals("c", query.queryParameter("target"))
        assertNull(query.queryParameter("startDate"))
    }

    @Test
    fun changesAnAccount() = runBlocking {
        val api = StubApi(200 to "{}")
        api.client.suspendComments("a", "temporary", 24, "Repeated spam")
        api.client.suspendComments("a", "permanent", null, "Repeated spam")
        api.client.requireCommentReview("a", true, "Watch")
        api.client.unban("a")
        api.client.revokeModerator("a")
        assertEquals(
            listOf(
                """POST admin/users/a/suspend-comments {"suspension_type":"temporary","reason":"Repeated spam","duration_hours":24}""",
                """POST admin/users/a/suspend-comments {"suspension_type":"permanent","reason":"Repeated spam"}""",
                """POST admin/users/a/toggle-comment-review {"require_review":true,"reason":"Watch"}""",
                "POST admin/users/a/unban",
                """DELETE admin/moderators/a {"reason":"Platform moderator access revoked"}""",
            ),
            api.sent,
        )
    }

    @Test
    fun saysWhenTheAccountCannot() {
        val refused = ApiError.Server(403, "Forbidden", "FORBIDDEN")
        assertEquals("Not allowed", refused.title("reports"))
        assertEquals("This account can't do that.", refused.advice)
        assertEquals(
            "Turn on two-factor sign-in on clpr.tv, then try again.",
            ApiError.Server(403, "MFA", "MFA_REQUIRED").advice,
        )
    }
}
