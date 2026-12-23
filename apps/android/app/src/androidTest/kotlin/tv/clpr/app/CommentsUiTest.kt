package tv.clpr.app

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"
private const val FRIEND = "00000000-0000-4000-8000-000000000008"
private const val FRIEND_COMMENT = "00000000-0000-4000-8000-0000000000c1"

class CommentsUiTest : UiTest() {
    private fun comment(number: Int, name: String, content: String, replies: String = "") =
        """{"id": "00000000-0000-4000-8000-0000000000c$number",
        "user_id": "${if (name == "Friend") FRIEND else viewer.id}", "content": "$content", "vote_score": 2,
        "is_edited": false, "is_removed": false, "created_at": "2026-11-16T12:00:00Z",
        "author_username": "${name.lowercase().substringBefore(' ')}", "author_display_name": "$name",
        "author_avatar_url": null, "reply_count": ${if (replies.isEmpty()) 0 else 1}, "replies": [$replies]}"""

    private val thread: String
        get() {
            val deep = comment(5, "Fixture viewer", "Five deep")
            val four = comment(4, "Friend", "Four deep", deep)
            val three = comment(3, "Fixture viewer", "Three deep", four)
            val two = comment(2, "Friend", "Two deep", three)
            val reply = comment(6, "Fixture viewer", "Agreed, I replayed it four times.", two)
            val first = comment(
                1, "Friend",
                "The timing on this is **perfect**. See [the rules](https://clpr.tv/community-rules).\\n\\n" +
                    "> Quoted line\\n\\n- one\\n- two",
                reply,
            )
            return """{"comments": [$first], "has_more": false, "next_cursor": 1}"""
        }

    private fun clip() = listOf(
        Stub(null, 200, feed()),
        Stub("GET clips/$CLIP", 200, fixture("clip-detail")),
        Stub("GET clips/$CLIP/topics", 200, fixture("clip-topics")),
        Stub("GET auth/me", 200, VIEWER_JSON),
    )

    private fun openClip() = tap(hasContentDescription("Number 1, Native contract fixture", substring = true))

    private fun tapFirst(start: String) {
        val button = hasContentDescription(start, substring = true)
        waitFor(button)
        rule.onAllNodes(button).onFirst().performScrollTo().performClick()
    }

    @Test
    fun readsWritesAndReportsComments() {
        val api = launch(
            clip() + listOf(
                Stub("GET users/me/blocked", 200, """{"data": null, "pagination": {"total": 0}}"""),
                Stub("GET clips/$CLIP/comments", 200, thread),
                Stub("POST comments/$FRIEND_COMMENT/vote", 200, "{}"),
                Stub("POST clips/$CLIP/comments", 201, comment(9, "Fixture viewer", "Watching it again.")),
                Stub("POST reports", 201, "{}"),
                Stub("POST users/$FRIEND/block", 200, "{}"),
            ),
            viewer,
        )
        openClip()
        tap(hasText("Comments"))
        waitFor(hasText("Quoted line"))
        checkAccessibility()
        shot("comments")

        tapFirst("Upvote, Friend")
        waitFor(hasContentDescription("Score 3"))
        tapFirst("Reply to Friend")
        waitFor(hasText("Replying to Friend"))
        rule.onNode(hasSetTextAction()).performTextInput("Watching it again.")
        shot("replying")
        checkAccessibility()
        tap(hasContentDescription("Post comment"))
        waitFor(hasText("Watching it again."))
        assertTrue(
            "POST clips/$CLIP/comments {\"content\":\"Watching it again.\",\"parent_comment_id\":\"$FRIEND_COMMENT\"}"
                in api.sent,
        )

        rule.onNode(hasText("View 1 reply")).performScrollTo().performClick()
        waitFor(hasText("Thread") and isHeading())
        waitFor(hasText("Five deep"))
        checkAccessibility()
        shot("thread")
        tap(hasContentDescription("Back"))

        tapFirst("More for Friend")
        tap(hasText("Report"))
        waitFor(hasText("Send report"))
        checkAccessibility()
        shot("report")
        rule.onNode(hasText("Send report")).performScrollTo().performClick()
        waitFor(hasText("Report sent. Thank you."))

        tapFirst("More for Friend")
        tap(hasText("Block Friend"))
        waitFor(hasText("Block Friend?"))
        shot("block")
        tap(hasText("Block"))
        waitFor(hasText("You blocked Friend."))
        shot("blocked in thread")
        checkAccessibility()
    }

    /** Signing in from a report carries on to the report. */
    @Test
    fun asksToSignInBeforeReportingAndThenCarriesOn() {
        launch(clip() + Stub("POST auth/test-login", 200, fixture("auth-session")))
        openClip()
        waitFor(hasText("Report this clip"))
        rule.onNode(hasText("Report this clip")).performScrollTo().performClick()
        waitFor(hasText("Sign in to report this clip."))
        rule.onNode(hasText("Use a test account")).performScrollTo().performClick()
        // Setup is offered once on a device to an account that hasn't done it.
        runCatching { tap(hasText("Skip for now"), 5_000) }
        waitFor(hasText("Send report"))
    }

    @Test
    fun listsAndUnblocksBlockedPeople() {
        val api = launch(
            listOf(
                Stub(null, 200, feed()),
                Stub("GET auth/me", 200, VIEWER_JSON),
                Stub(
                    "GET users/me/blocked", 200,
                    """{"data": [{"id": "$FRIEND", "username": "friend", "display_name": "Friend",
                    "avatar_url": null}], "pagination": {"total": 1}}""",
                ),
                Stub("DELETE users/$FRIEND/block", 200, "{}"),
            ),
            viewer,
        )
        openTab("You")
        tap(hasContentDescription("Blocked users"))
        waitFor(hasContentDescription("Unblock Friend"))
        checkAccessibility()
        shot("blocked users")
        tap(hasContentDescription("Unblock Friend"))
        waitFor(hasContentDescription("Block Friend"))
        assertTrue("DELETE users/$FRIEND/block" in api.sent)
    }

    @Test
    fun commentsOnAClipLive() {
        launchLive()
        val rows = hasContentDescription("Number 1, ", substring = true)
        waitFor(rows, 30_000)
        rule.onNode(rows).performClick()
        tap(hasText("Comments", substring = true) and hasClickAction(), 30_000)
        tap(hasContentDescription("Sort, Best"), 30_000)
        tap(hasText("New"))
        val written = "Android live check ${System.currentTimeMillis()}"
        waitFor(hasSetTextAction())
        rule.onNode(hasSetTextAction()).performTextInput(written)
        tap(hasContentDescription("Post comment"))
        // The box holds the same words until the comment is posted.
        waitFor(hasText(written) and !hasSetTextAction(), 30_000)
        rule.onNode(hasText(written) and !hasSetTextAction()).assertIsDisplayed()
        shot("live comments")
        // The disposable backend's clock can put older comments above the new one.
        tap(hasContentDescription("More for Mobile Viewer: $written"))
        tap(hasText("Delete"))
        waitFor(hasText("Delete this comment?"))
        tap(hasText("Delete"))
        waitFor(hasText("Deleted by its author"), 30_000)
    }
}
