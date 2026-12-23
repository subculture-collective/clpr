package tv.clpr.app

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"
private const val COMMENT_FLAG = "00000000-0000-4000-8000-0000000000a1"
private const val CLIP_FLAG = "00000000-0000-4000-8000-0000000000a2"
private const val SUBMISSION = "00000000-0000-4000-8000-0000000000c1"
private const val REPORT = "00000000-0000-4000-8000-0000000000d1"
private const val PERSON = "00000000-0000-4000-8000-0000000000e1"
private const val MODERATOR = "00000000-0000-4000-8000-0000000000e2"
private const val DATE = "2026-12-01T12:00:00Z"

class ModerationUiTest : UiTest() {
    @Test
    fun aModeratorWorksTheQueues() {
        start(
            "moderator",
            Stub("POST admin/moderation/$COMMENT_FLAG/approve", 200, "{}"),
            Stub("POST admin/moderation/$COMMENT_FLAG/reject", 200, "{}"),
            Stub("POST admin/moderation/bulk", 200, """{"processed": 2, "total": 2}"""),
            Stub("POST admin/submissions/$SUBMISSION/reject", 409, """{"error": "This was already handled."}"""),
            Stub("POST admin/submissions/$SUBMISSION/approve", 200, "{}"),
        )
        openSection("Moderation")
        waitFor(rowNamed("Submissions"))
        assertTrue(rule.onAllNodes(rowNamed("Reports")).fetchSemanticsNodes().isEmpty())
        shot("moderation as a moderator")
        checkAccessibility()

        openRow("Review queue")
        waitFor(hasText("Reason: toxicity"))
        shot("review queue")
        checkAccessibility()
        tapFirst("Approve")
        see("Approved.")
        tapFirst("Reject")
        type("Unkind")
        shot("reject flagged")
        checkAccessibility()
        tapInDialog("Reject")
        see("Rejected and removed.")
        tap(hasText("Select"))
        tap(hasText("Select all"))
        shot("choosing several")
        checkAccessibility()
        tap(hasText("Reject 2"))
        waitFor(hasText("Reject 2 items?"))
        shot("reject several")
        tapInDialog("Reject and remove")
        see("2 of 2 items rejected and removed.")
        assertSent("POST admin/moderation/$COMMENT_FLAG/approve")
        assertSent("""POST admin/moderation/$COMMENT_FLAG/reject {"reason":"Unkind"}""")
        assertSent("""POST admin/moderation/bulk {"item_ids":["$COMMENT_FLAG","$CLIP_FLAG"],"action":"reject"}""")
        back()

        openRow("Submissions")
        waitFor(rowNamed("Submitted fixture"))
        shot("submissions")
        checkAccessibility()
        openRow("Submitted fixture")
        waitFor(hasContentDescription("Play", substring = true))
        shot("submission")
        checkAccessibility()
        rule.onNode(hasText("Reject") and hasClickAction()).performScrollTo().performClick()
        type("Not a highlight")
        shot("reject submission")
        tapInDialog("Reject")
        waitFor(hasText("This was already handled."))
        tapInDialog("Back")
        rule.onNode(hasText("Approve") and hasClickAction()).performScrollTo().performClick()
        waitFor(rowNamed("Submitted fixture"))
        assertSent("""POST admin/submissions/$SUBMISSION/reject {"reason":"Not a highlight"}""")
        assertSent("POST admin/submissions/$SUBMISSION/approve")
    }

    @Test
    fun anAdminLooksAfterPeople() {
        start(
            "admin",
            Stub("GET admin/reports", 200, """{"data": [$report], "meta": {"page": 1, "total": 1, "total_pages": 1}}"""),
            Stub("GET admin/reports/$REPORT", 200, """{"report": $report, "reporter": {"username": "viewer"}}"""),
            Stub("PUT admin/reports/$REPORT", 200, "{}"),
            Stub("PUT clips/$CLIP", 200, "{}"),
            Stub(
                "GET admin/moderators", 200,
                """{"items": [${person(MODERATOR, "helper", "moderator")}], "page": 1, "total_pages": 1}""",
            ),
            Stub("POST admin/moderators", 201, "{}"),
            Stub("DELETE admin/moderators/$MODERATOR", 200, "{}"),
            Stub("GET moderation/audit-logs", 200, auditLog),
            Stub("PATCH admin/users/$PERSON/karma", 200, "{}"),
            Stub("PATCH admin/users/$PERSON/role", 200, "{}"),
            Stub("POST admin/users/$PERSON/ban", 200, "{}"),
        )
        openSection("Moderation")
        waitFor(rowNamed("People"))
        shot("moderation as an admin")
        checkAccessibility()

        openRow("Reports")
        waitFor(rowNamed("Spam"))
        shot("reports")
        checkAccessibility()
        openRow("Spam")
        waitFor(hasText("Reported by"))
        shot("report")
        checkAccessibility()
        rule.onNode(hasText("Dismiss") and hasClickAction()).performScrollTo().performClick()
        waitFor(hasText("Dismiss this report?"))
        shot("dismiss report")
        tapInDialog("Dismiss")
        see("Report dismissed.")
        assertSent("""PUT admin/reports/$REPORT {"status":"dismissed","action":"mark_false"}""")
        back()
        back()

        openRow("Clips")
        tap(hasText("All clips"))
        val remove = hasContentDescription("Remove Native contract fixture")
        waitFor(remove)
        shot("clips to remove")
        checkAccessibility()
        tap(remove)
        shot("remove clip")
        checkAccessibility()
        tapInDialog("Remove")
        see("Clip removed.")
        assertSent("""PUT clips/$CLIP {"is_removed":true,"removed_reason":"Removed by a moderator"}""")
        back()

        openRow("Moderators")
        waitFor(hasText("@helper"))
        shot("moderators")
        checkAccessibility()
        tap(hasContentDescription("Revoke Fixture helper"))
        waitFor(hasText("Revoke moderator access?"))
        shot("revoke moderator")
        tapInDialog("Revoke")
        see("Access revoked.")
        tap(hasContentDescription("Add moderator"))
        rule.onNode(hasSetTextAction() and hasText("Search by username")).performTextInput("fix")
        tap(hasText("@member"))
        shot("add moderator")
        checkAccessibility()
        tapInDialog("Add")
        see("Fixture member is now a moderator.")
        assertSent("""DELETE admin/moderators/$MODERATOR {"reason":"Platform moderator access revoked"}""")
        assertSent("""POST admin/moderators {"user_id":"$PERSON"}""")
        back()

        openRow("Audit logs")
        waitFor(hasText("User banned"))
        shot("audit log")
        checkAccessibility()
        back()

        openRow("People")
        waitFor(rowNamed("Fixture member"))
        shot("people")
        checkAccessibility()
        openRow("Fixture member")
        waitFor(hasText("Change karma"))
        shot("person")
        checkAccessibility()
        tapButton("Change karma")
        type("40")
        tapInDialog("Save")
        see("Saved Fixture member's account.")
        tapButton("Promote to moderator")
        waitFor(hasText("Promote to moderator?"))
        shot("promote")
        tapInDialog("Promote to moderator")
        see("Fixture member is now a moderator.")
        tapButton("Ban")
        type("Spamming every clip")
        shot("ban")
        checkAccessibility()
        tapInDialog("Ban")
        see("Saved Fixture member's account.")
        assertSent("""PATCH admin/users/$PERSON/karma {"karma_points":40}""")
        assertSent("""PATCH admin/users/$PERSON/role {"role":"moderator"}""")
        assertSent("""POST admin/users/$PERSON/ban {"reason":"Spamming every clip"}""")
    }

    /** Dismisses a report and removes a comment, both made here. */
    @Test
    fun moderatesAgainstTheDisposableApi() {
        launchLive("mobile-admin")
        val friend = signedIn("mobile-friend")
        val reporter = signedIn("mobile-viewer")
        val words = "Android moderation check ${System.currentTimeMillis()}"
        val clip = runBlocking { friend.clips(1).items.first().id }
        val comment = runBlocking { friend.postComment(clip, words, null) }
        try {
            runBlocking { reporter.report(ReportTarget(ReportTarget.Kind.Comment, comment.id), ReportReason.Spam, words) }
            openTab("You")
            openRow("Moderation")
            openRow("Reports")
            val report = hasContentDescription(words, substring = true)
            waitFor(report, 30_000)
            shot("live reports")
            rule.onNode(report).performClick()
            waitFor(hasText("Reported by"), 30_000)
            shot("live report")
            tapButton("Dismiss")
            tapInDialog("Dismiss")
            see("Report dismissed.")
            back()
            back()

            openRow("People")
            val box = hasSetTextAction() and hasText("Search by username or email")
            rule.onNode(box).performTextInput("mobile-viewer")
            rule.onNode(box).performImeAction()
            waitFor(hasContentDescription("@mobile-viewer", substring = true), 30_000)
            shot("live people")
            tap(hasContentDescription("@mobile-viewer", substring = true))
            waitFor(hasText("Change karma"), 30_000)
            shot("live person")
            back()
            back()
            openRow("Moderators")
            waitFor(hasText("@mobile-mod"), 30_000)
            shot("live moderators")
            back()
            openRow("Audit logs")
            waitFor(hasText("When"), 30_000)
            shot("live audit log")
            back()
            openRow("Review queue")
            waitFor(hasText("pending", substring = true), 30_000)
            shot("live queue")
            back()
            back()

            openTab("Clips")
            tap(hasContentDescription("Number 1, ", substring = true), 30_000)
            tap(hasText("Comments", substring = true), 30_000)
            tap(hasContentDescription("Sort, Best"), 30_000)
            tap(hasText("New"))
            tap(hasContentDescription("More for Mobile Friend: $words"), 30_000)
            tap(hasText("Remove"))
            waitFor(hasText("Remove this comment?"))
            shot("live remove comment")
            tapInDialog("Remove")
            waitFor(hasText("Removed by a moderator"), 30_000)
        } finally {
            runCatching { runBlocking { friend.deleteComment(comment.id) } }
        }
    }

    @Test
    fun hidesModerationFromOtherAccountsOnTheDisposableApi() {
        launchLive()
        openTab("You")
        waitFor(rowNamed("Help and privacy"))
        assertTrue(rule.onAllNodes(rowNamed("Moderation")).fetchSemanticsNodes().isEmpty())
    }

    private fun signedIn(username: String): ApiClient {
        val session = Session(ApiClient(OkHttpClient(), BuildConfig.API_BASE_URL.toHttpUrl()))
        runBlocking { session.signIn(session.api.signInAsTestAccount(username)) }
        return session.api
    }

    private lateinit var stubs: StubApi

    private fun start(role: String, vararg answers: Stub): StubApi {
        val account = VIEWER_JSON.replace("\"user\"", "\"$role\"")
        val submission = """{"id": "$SUBMISSION", "twitch_clip_id": "Fixture", "custom_title": "Submitted fixture",
            "twitch_clip_url": "https://clips.twitch.tv/Fixture", "broadcaster_name": "Fixture channel",
            "creator_name": "Fixture clipper", "game_name": "Fixture game", "is_nsfw": false,
            "submission_reason": "A good moment", "view_count": 12, "duration": 30, "created_at": "$DATE",
            "user": {"username": "submitter", "display_name": "Fixture submitter", "karma_points": 4, "role": "user"}}"""
        val people = """{"users": [${person(PERSON, "member", "user")}], "total": 1, "page": 1, "per_page": 25,
            "summary": {"signed_in_users": 1, "unclaimed_creators": 0, "staff": 0, "other": 0}}"""
        stubs = launch(
            listOf(
                Stub(null, 200, fixture("clips-populated")),
                Stub("GET clips/$CLIP", 200, fixture("clip-detail")),
                Stub("GET auth/me", 200, account),
                Stub("GET admin/moderation/queue", 200, """{"data": [$flags]}"""),
                Stub(
                    "GET admin/moderation/queue/stats", 200,
                    """{"data": {"total_pending": 2, "total_approved": 5, "total_rejected": 1,
                        "high_priority_count": 1}}""",
                ),
                Stub(
                    "GET admin/submissions", 200,
                    """{"data": [$submission], "meta": {"page": 1, "total": 1, "total_pages": 1}}""",
                ),
                Stub("GET admin/users", 200, people),
            ) + answers,
            viewer.copy(role = role),
        )
        return stubs
    }

    private val flags = """{"id": "$COMMENT_FLAG", "content_type": "comment", "content_id": "$CLIP", "priority": 80,
        "reason": "toxicity", "status": "pending", "report_count": 2, "auto_flagged": true, "confidence_score": 0.92,
        "content_excerpt": "Not a kind comment", "content_author": "someone", "created_at": "$DATE",
        "content_url": "/clip/$CLIP#comment-$CLIP"},
        {"id": "$CLIP_FLAG", "content_type": "clip", "content_id": "$CLIP", "priority": 20, "reason": "nsfw",
        "status": "pending", "created_at": "$DATE"}"""

    private val report = """{"id": "$REPORT", "reportable_type": "clip", "reportable_id": "$CLIP", "reason": "spam",
        "description": "Looks like an advert", "status": "pending", "created_at": "$DATE"}"""

    private val auditLog = """{"logs": [{"id": "$REPORT", "action": "ban_user", "entityType": "user",
        "actor": {"id": "$MODERATOR", "username": "helper"}, "reason": "Spam", "createdAt": "$DATE"}],
        "total": 1, "limit": 50, "offset": 0}"""

    private fun person(id: String, username: String, role: String) =
        """{"id": "$id", "username": "$username", "display_name": "Fixture $username", "role": "$role",
            "karma_points": 3, "is_banned": false, "created_at": "$DATE"}"""

    private fun openSection(name: String) {
        openTab("You")
        openRow(name)
    }

    private fun assertSent(request: String) = assertTrue("$request not in ${stubs.sent}", request in stubs.sent)

    private fun back() = tap(hasContentDescription("Back"))

    private fun rowNamed(title: String) = SemanticsMatcher("row named $title") { node ->
        node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty().any { it.startsWith("$title, ") }
    }

    /** Waits for a short message, then for it to stop covering the bottom of the screen. */
    @OptIn(ExperimentalTestApi::class)
    private fun see(message: String) {
        waitFor(hasText(message), 30_000)
        rule.waitUntilDoesNotExist(hasText(message), 10_000)
    }

    private fun tapFirst(text: String) {
        waitFor(hasText(text) and hasClickAction())
        rule.onAllNodes(hasText(text) and hasClickAction()).onFirst().performClick()
    }

    private fun tapButton(text: String) {
        waitFor(hasText(text) and hasClickAction())
        rule.onNode(hasText(text) and hasClickAction()).performScrollTo().performClick()
    }

    private fun tapInDialog(text: String) =
        tap((hasText(text) or hasContentDescription(text)) and hasAnyAncestor(isDialog()))

    /** Types into the first box of the dialog. */
    private fun type(text: String) {
        val box = hasSetTextAction() and hasAnyAncestor(isDialog())
        waitFor(box)
        rule.onAllNodes(box).onFirst().performTextInput(text)
    }
}
