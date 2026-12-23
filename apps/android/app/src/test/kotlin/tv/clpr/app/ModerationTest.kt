package tv.clpr.app

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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

    @Test
    fun saysWhatWasReported() = runBlocking {
        fun report(type: String, subject: String = "null") = """{"id": "a", "reportable_type": "$type",
            "reportable_id": "b", "reason": "spam", "status": "pending", "created_at": "2026-12-01T12:00:00Z",
            "subject": $subject}"""
        val reports = listOf(
            report("comment", """{"username": "al", "clip_title": "A clip", "comment": "Buy this", "is_removed": false}"""),
            report("comment", """{"username": "al", "comment": "[removed]", "is_removed": true}"""),
            report("clip", """{"clip_title": "A clip", "is_removed": true}"""),
            report("user", """{"username": "al", "is_removed": false}"""),
            report("clip"),
        )
        val api = StubApi(200 to """{"data": $reports, "meta": {"page": 1, "total": 5, "total_pages": 1}}""")
        assertEquals(
            listOf(
                "Buy this", "This comment was already removed.", "A clip (already removed)", "al",
                "This clip no longer exists.",
            ),
            api.client.reports(null, null, 1).page().items.map(Report::about),
        )
    }

    /** The audit log is the one answer with camelCase names. */
    @Test
    fun readsTheAuditLog() = runBlocking {
        val api = StubApi(
            200 to """{"logs": [{"id": "a", "action": "ban_user", "entityType": "comment_suspension",
                "actor": {"id": "b", "username": "mod"}, "target": {"id": "c", "username": ""}, "reason": "Spam",
                "createdAt": "2026-12-01T12:00:00Z"}, {"id": "d", "action": "ban_user", "entityType": "user",
                "actor": {"id": "b", "username": "mod"}, "target": {"id": "c", "username": "al"},
                "createdAt": "2026-12-01T12:00:00Z"}], "total": 51, "limit": 50, "offset": 0}""",
        )
        val page = api.client.auditLog(AuditAction.BanUser, AuditPeriod.All, "spam", "c", 0)
        assertEquals(50, page.next)
        assertEquals("User banned", page.items.first().title)
        assertEquals("By mod · Comment Suspension · today", page.items.first().detail("today"))
        assertEquals("By mod · About al · today", page.items.last().detail("today"))
        val query = api.requests.single()
        assertEquals("ban_user", query.queryParameter("action"))
        assertEquals("c", query.queryParameter("target"))
        assertNull(query.queryParameter("startDate"))
    }

    @Test
    fun refusesAnAuditLogItCannotRead() = runBlocking {
        val problem = runCatching {
            StubApi(200 to "<html>").client.auditLog(AuditAction.All, AuditPeriod.All, "", null, 0)
        }
        assertEquals(ApiError.InvalidResponse, problem.exceptionOrNull())
    }

    /** Other names may contain this one, so the person can be on any page. */
    @Test
    fun findsAPersonOnALaterPage() = runBlocking {
        fun page(number: Int, id: String) = """{"users": [{"id": "$id", "username": "al", "display_name": "Al",
            "role": "user", "karma_points": 0, "is_banned": false, "created_at": "2026-12-01T12:00:00Z"}],
            "total": 101, "page": $number, "per_page": 100}"""
        val api = StubApi(200 to page(1, "other"), 200 to page(2, "wanted"))
        assertEquals("wanted", api.client.person("wanted", "al").id)
        assertEquals(listOf("1", "2"), api.requests.map { it.queryParameter("page") })
        val missing = runCatching { StubApi(200 to page(2, "other")).client.person("wanted", "al") }
        assertEquals(ApiError.Server(404, null, null), missing.exceptionOrNull())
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

    @Test
    fun keepsAnAdminsScriptFilters() = runBlocking {
        val script = """{"id": "a", "name": "Picks", "sort": "top", "timeframe": "week", "clip_limit": 10,
            "visibility": "public", "is_active": true, "schedule": "hourly", "strategy": "sleeper_hits",
            "game_id": "509658", "exclude_tags": ["spoiler"], "min_view_count": 5, "exclude_nsfw": false,
            "top_10k_streamers": true, "retention_days": 30}"""
        val api = StubApi(200 to """{"data": [$script]}""", 200 to "{}")
        val found = api.client.smartPlaylists(ScriptOwner.Platform).single()
        assertEquals(true, found.filters.top10KStreamers)
        assertEquals(false, found.filters.excludeNsfw)
        assertEquals(5, found.filters.minViewCount)
        api.client.updateSmartPlaylist("a", found.rules, ScriptOwner.Platform, found.filters.copy(excludeTags = emptyList()))
        val sent = api.sent.last()
        assertTrue(sent.startsWith("PUT admin/playlist-scripts/a "))
        for (field in listOf(
            """"top_10k_streamers":true""", """"strategy":"sleeper_hits"""", """"schedule":"hourly"""",
            """"exclude_tags":[]""",
        )) assertTrue(field, field in sent)
        // An empty text would be kept, and then match no clips.
        for (name in listOf("tag", "language", "seed_clip_id")) assertFalse(name, "\"$name\":" in sent)
    }

    @Test
    fun readsEveryPageOfACollection() = runBlocking {
        val clip = """{"id": "$CLIP", "twitch_clip_id": "a", "twitch_clip_url": "https://clips.twitch.tv/a",
            "title": "One", "creator_name": "c", "broadcaster_name": "b", "view_count": 1, "vote_score": 0,
            "created_at": "2026-12-01T12:00:00Z", "is_nsfw": false}"""
        val api = StubApi(200 to """{"clips": [$clip], "has_more": true}""", 200 to """{"clips": null, "has_more": false}""")
        assertEquals(1, api.client.curatedClips("a").size)
        assertEquals("100", api.requests[1].queryParameter("offset"))
        assertEquals("100", api.requests[1].queryParameter("limit"))
    }

    @Test
    fun readsSubmissionsFromAnywhere() = runBlocking {
        fun submission(id: String, url: String, source: String) = """{"id": "$id", "twitch_clip_id": "$id",
            "twitch_clip_url": "$url", "is_nsfw": false, "view_count": 0, "created_at": "2026-12-01T12:00:00Z", $source}"""
        val body = listOf(
            submission("a", "https://clips.twitch.tv/a", """"source_type": "twitch", "source_platform": "twitch""""),
            submission("b", "https://youtu.be/b", """"source_type": "external", "source_platform": "youtube""""),
            submission("c", "", """"source_type": "upload", "source_platform": """""),
        ).joinToString()
        val api = StubApi(200 to """{"data": [$body], "meta": {"page": 1, "total": 3, "total_pages": 1}}""")
        val clips = api.client.pendingSubmissions(1).page().items.map { it.clip }
        assertEquals(listOf("Twitch", "YouTube", null), clips.map { it.origin })
        assertEquals(listOf(Clip.Player.Twitch, Clip.Player.None, Clip.Player.None), clips.map { it.player })
    }

    /** The review queue answers 415 to a type with a charset. */
    @Test
    fun sendsJsonWithoutACharset() {
        val request = StubApi().client.request(Method.POST, "admin/moderation/a/reject", buildJsonObject { put("reason", "é") })
        assertEquals("application/json", request.body?.contentType().toString())
    }

    @Test
    fun namesASlugAndReadsAFailedWebhook() {
        assertEquals("speed-runs-co", topicSlug("  Speed runs & Co.! "))
        val failure = json.decodeFromString<WebhookFailure>(
            """{"id": "a", "event_type": "clip.submitted", "payload": "{\"a\":1}", "error_message": "timeout",
                "attempt_count": 3, "moved_to_dlq_at": "2026-12-01T12:00:00Z",
                "replayed_at": "2026-12-02T12:00:00Z", "replay_successful": false}""",
        )
        assertEquals("Replay failed", failure.state)
        assertTrue("\n" in failure.readablePayload)
    }
}
