package tv.clpr.app

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.onAllNodesWithText
import org.junit.Assert.assertEquals
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"

/** Clips that Twitch's player can't show. */
class UploadedClipUiTest : UiTest() {
    private val fromYouTube = clip(""""source_type": "external", "source_platform": "youtube"""")
    private val uploaded = clip(""""source_type": "upload", "video_url": "https://clpr.invalid/clip.mp4"""")

    @Test
    fun sendsAYouTubeClipToYouTube() {
        launch(listOf(Stub(null, 200, feed()), Stub("GET clips/$CLIP", 200, fromYouTube)))
        openRow("Number 1, Native contract fixture")
        waitFor(hasText("This clip only plays on YouTube."))
        waitFor(hasText("Watch on YouTube") and hasClickAction())
        rule.onNode(hasContentDescription("Play clip")).assertDoesNotExist()
        shot("youtube clip")
        checkAccessibility()
    }

    @Test
    fun playsAnUploadUpright() {
        launch(listOf(Stub(null, 200, feed()), Stub("GET clips/$CLIP", 200, uploaded)))
        openRow("Number 1, Native contract fixture")
        // Twitch's player would ask to turn the phone first.
        tap(hasContentDescription("Play clip"))
        waitFor(hasText("This video didn't play. Check your connection and try again."), 30_000)
        assertEquals(0, rule.onAllNodesWithText("Watch on", substring = true).fetchSemanticsNodes().size)
        shot("upload failed")
        checkAccessibility()
    }

    private fun clip(fields: String): String {
        val twitch = "\"source_type\": \"twitch\",\n    \"source_platform\": \"twitch\""
        return fixture("clip-detail").also { check(twitch in it) }.replace(twitch, fields)
    }
}
