package tv.clpr.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

private const val PREVIEW = """{"success": true, "data": {"title": "A great play", "streamer_name": "Fixture Channel",
    "game_name": "Just Chatting", "view_count": 12, "thumbnail_url": ""}}"""
private const val SUBMISSION = """{"id": "00000000-0000-4000-8000-000000000021", "title": "A great play",
    "status": "pending", "created_at": "2026-12-22T10:00:00Z"}"""

class SubmitUiTest : UiTest() {
    @Before
    fun forgetTheDraft() {
        InstrumentationRegistry.getInstrumentation().targetContext
            .getSharedPreferences("submission", Context.MODE_PRIVATE).edit().clear().commit()
    }

    private val link = hasText("Clip link") and hasSetTextAction()

    private fun press(text: String) {
        val button = hasText(text) and hasClickAction()
        waitFor(button)
        rule.onNode(button).performScrollTo().performClick()
    }

    @Test
    fun submitsAClipAndListsIt() {
        val api = launch(
            listOf(
                Stub(null, 200, feed()),
                Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET submissions/check/Fixture", 200, """{"exists": false, "can_be_claimed": false}"""),
                Stub("GET submissions/metadata", 200, PREVIEW),
                Stub("POST submissions", 201, """{"submission": $SUBMISSION}"""),
                Stub(
                    "GET submissions", 200,
                    """{"meta": {"page": 1, "total_pages": 1}, "data": [{"id": "00000000-0000-4000-8000-000000000022",
                    "custom_title": "An old play", "status": "rejected", "rejection_reason": "Too short",
                    "broadcaster_name": "Fixture Channel", "tags": ["funny"],
                    "created_at": "2026-12-01T10:00:00Z", "reviewed_at": "2026-12-02T10:00:00Z"}]}""",
                ),
                Stub(
                    "GET submissions/stats", 200,
                    """{"data": {"total_submissions": 4, "approved_count": 1, "rejected_count": 1,
                    "pending_count": 2, "approval_rate": 25}}""",
                ),
            ),
            viewer,
        )
        tap(hasContentDescription("Submit a clip"))
        waitFor(link)
        rule.onNode(link).performTextInput("https://clips.twitch.tv/Fixture")
        waitFor(hasText("Fixture Channel · Just Chatting", substring = true))
        checkAccessibility()
        shot("submit preview")
        press("Submit clip")
        waitFor(hasText("Clip submitted"))
        checkAccessibility()
        shot("submitted")
        assertTrue(
            api.sent.toString(),
            "POST submissions {\"clip_url\":\"https://clips.twitch.tv/Fixture\",\"custom_title\":\"A great play\"," +
                "\"tags\":[\"just-chatting\"],\"is_nsfw\":false}" in api.sent,
        )
        press("My submissions")
        waitFor(hasText("Reason: Too short", substring = true))
        checkAccessibility()
        shot("my submissions")
    }

    @Test
    fun opensASharedLinkAndSaysWhyItWasRefused() {
        val api = StubApi(
            listOf(
                Stub(null, 200, feed()),
                Stub("GET auth/me", 200, VIEWER_JSON),
                Stub(
                    "POST submissions", 400,
                    """{"error": "Your account has been banned and cannot submit clips."}""",
                ),
            ),
            viewer,
        )
        val session = Session(api.client)
        rule.setContent { ClprApp(session, shared = "Look https://youtu.be/fixture") }
        waitFor(link and hasText("https://youtu.be/fixture"))
        press("Submit clip")
        waitFor(hasText("Your account has been banned and cannot submit clips."))
        checkAccessibility()
        shot("refused")
        rule.onNode(hasText("Video file") and hasClickAction()).performScrollTo().performClick()
        waitFor(hasText("Choose a video"))
        checkAccessibility()
        shot("upload")
    }

    /** What another app shares goes to the submit screen that is open, which asks before it drops what was typed. */
    @Test
    fun takesALinkSharedWhileSubmitting() {
        val api = StubApi(listOf(Stub(null, 200, feed()), Stub("GET auth/me", 200, VIEWER_JSON)), viewer)
        var shared by mutableStateOf<String?>("https://youtu.be/first")
        rule.setContent { ClprApp(remember { Session(api.client) }, shared = shared, onSharedOpened = { shared = null }) }
        waitFor(link and hasText("https://youtu.be/first"))
        shared = "Look https://youtu.be/second"
        waitFor(link and hasText("https://youtu.be/second"))
        rule.onNode(hasText("Title") and hasSetTextAction()).performScrollTo().performTextInput("My own title")
        shared = "https://youtu.be/third"
        waitFor(hasText("Start over with the shared clip?"))
        checkAccessibility()
        shot("start over")
        tap(hasText("Cancel"))
        waitFor(link and hasText("https://youtu.be/second"))
        shared = "https://youtu.be/third"
        tap(hasText("Start over"))
        waitFor(link and hasText("https://youtu.be/third"))
        assertTrue(rule.onAllNodes(hasText("My own title")).fetchSemanticsNodes().isEmpty())
    }

    /** The submission it makes is rejected again, so it doesn't wait in the moderators' queue. */
    @Test
    fun submitsLive() {
        val session = launchLive()
        val slug = "clpr-e2e-android-${System.currentTimeMillis()}"
        tap(hasContentDescription("Submit a clip"), 30_000)
        waitFor(link)
        rule.onNode(link).performTextInput("https://clips.twitch.tv/$slug")
        waitFor(hasText("Fixture Channel", substring = true), 30_000)
        shot("live submit")
        press("Submit clip")
        waitFor(hasText("Clip submitted"), 30_000)
        press("My submissions")
        waitFor(hasText("Candidate submission $slug", substring = true), 30_000)
        shot("live submissions")
        runBlocking {
            val mine = session.api.submissions(1).items.filterIsInstance<SubmissionEntry.Sent>()
            val id = mine.first { slug in it.submission.name }.id
            val moderator = ApiClient(OkHttpClient(), BuildConfig.API_BASE_URL.toHttpUrl())
            moderator.credentials.begin(moderator.signInAsTestAccount("mobile-mod"))
            moderator.send<JsonObject>(
                Method.POST, "admin/submissions/$id/reject", buildJsonObject { put("reason", "Test submission") },
            )
        }
    }
}
