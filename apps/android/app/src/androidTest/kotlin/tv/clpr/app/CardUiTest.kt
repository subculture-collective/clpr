package tv.clpr.app

import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Test

/** What rows and pages show about a clip, and the pages reached from them. */
@OptIn(ExperimentalTestApi::class)
class CardUiTest : UiTest() {
    private val fixtureClip = hasContentDescription("Native contract fixture, ", substring = true)

    @Test
    fun opensTheClipsOfWhoeverMadeOne() {
        val made = "\"creator_name\": \"Fixture creator\""
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()),
                Stub(
                    "GET clips/00000000-0000-4000-8000-000000000001", 200,
                    fixture("clip-detail").replace(made, "$made, \"creator_id\": \"fixture-creator\""),
                ),
                Stub("GET creators/fixture-creator/clips", 200, fixture("clips-populated")),
            ),
        )
        tap(hasContentDescription("Number 1, Native contract fixture, ", substring = true))
        tap(hasText("Clipped by Fixture creator"))
        waitFor(hasText("Clips made by Fixture creator"))
        waitFor(fixtureClip)
        shot("clipped by")
        checkAccessibility()
    }

    @Test
    fun playsACountdown() {
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()),
                Stub("GET countdowns", 200, fixture("countdowns-populated")),
                Stub("GET countdowns/2026-11-16/overall", 200, fixture("countdown-detail")),
                Stub("GET clips/00000000-0000-4000-8000-000000000001", 200, fixture("clip-detail")),
            ),
        )
        openTab("Browse")
        openRow("Daily countdowns")
        openRow("Top 10: Overall")
        waitFor(hasText("Play countdown"))
        shot("countdown")
        checkAccessibility()
        tap(hasText("Play countdown"))
        waitFor(hasText("1 of 1 · ", substring = true))
        waitFor(hasText("Open clip page"))
    }

    @Test
    fun showsHowFarEachClipInTheHistoryGot() {
        val clip = JSONObject(fixture("clip-detail")).getJSONObject("data")
        val entry = JSONObject().put("id", "00000000-0000-4000-8000-000000000003").put("progress_percent", 40)
            .put("progress_seconds", 12).put("duration_seconds", 30).put("completed", false)
            .put("watched_at", "2026-11-16T12:00:00Z").put("clip", clip)
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET watch-history", 200, JSONObject().put("history", JSONArray().put(entry)).toString()),
            ),
            account = viewer,
        )
        openTab("Library")
        openRow("Watch history")
        waitFor(hasContentDescription("0:12 of 0:30 · 40 percent watched", substring = true))
        waitFor(hasContentDescription("Resume", substring = true))
        shot("history")
        checkAccessibility()
    }

    @Test
    fun sortsATopicAndOpensARelatedCategory() {
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()),
                Stub("GET categories", 200, fixture("topics-populated")),
                Stub("GET categories/fixture-topic/clips", 200, fixture("topic-clips")),
                Stub(
                    "GET categories/fixture-topic/games", 200,
                    """{"games": [{"twitch_game_id": "fixture-category", "name": "Fixture category", "clip_count": 5}]}""",
                ),
                Stub("GET games/fixture-category", 200, CATEGORY_JSON),
                Stub("GET clips", 200, fixture("clips-populated")),
            ),
        )
        openTab("Browse")
        openRow("Topics")
        openRow("Fixture topic")
        waitFor(hasText("Fixture category · 5 clips"))
        tap(hasContentDescription("Sort: Hot"))
        tap(hasText("Top rated"))
        waitFor(hasContentDescription("Sort: Top rated · All time"))
        waitFor(fixtureClip)
        shot("topic")
        checkAccessibility()
        tap(hasText("Fixture category · 5 clips"))
        waitFor(hasText("Fixture category") and isHeading())
    }

    private companion object {
        const val CATEGORY_JSON = """{"game": {"id": "00000000-0000-4000-8000-000000000002",
            "twitch_game_id": "fixture-category", "clip_count": 1, "follower_count": 2, "is_following": false}}"""
    }
}
