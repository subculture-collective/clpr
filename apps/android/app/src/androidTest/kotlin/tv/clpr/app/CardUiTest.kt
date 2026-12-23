package tv.clpr.app

import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import org.junit.Test

/** What rows and pages show about a clip, and the pages reached from them. */
@OptIn(ExperimentalTestApi::class)
class CardUiTest : UiTest() {
    private val fixtureClip = hasContentDescription("Native contract fixture, ", substring = true)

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
