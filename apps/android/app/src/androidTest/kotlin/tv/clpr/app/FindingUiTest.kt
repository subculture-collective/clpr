package tv.clpr.app

import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

/** Search, and what Browse adds for finding clips. */
@OptIn(ExperimentalTestApi::class)
class FindingUiTest : UiTest() {
    private val field = hasSetTextAction()

    @Test
    fun searchesEverythingAndKeepsSavedSearches() {
        val found = fixture("search-populated").replace(
            "\"creators\": []",
            """"creators": [{"id": "00000000-0000-4000-8000-000000000005", "username": "fixture-fan",
                "display_name": "Fixture fan", "karma_points": 3, "bio": "Clips speedruns."}]""",
        )
        val api = launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET search/history", 200, """{"search_history": [{"query": "fixtures"}]}"""),
                Stub("DELETE search/history", 204, ""),
                Stub("GET search/trending", 200, """{"trending_searches": [{"query": "speedrun"}]}"""),
                Stub(
                    "GET search/suggestions", 200,
                    """{"suggestions": [{"text": "Fixture category", "type": "game"},
                    {"text": "Content: Funny", "type": "tag"}]}""",
                ),
                Stub("GET search", 200, found),
                Stub("GET games/trending", 200, fixture("categories-populated")), Stub("GET tags", 200, """{"tags": []}"""),
            ),
            viewer,
        )
        openTab("Search")
        waitFor(hasText("speedrun"))
        waitFor(hasText("fixtures"))
        shot("search start")
        checkAccessibility()
        tap(hasContentDescription("Clear recent searches"))
        waitFor(hasText("Clear recent searches?"))
        tap(hasText("Clear all"))
        rule.waitUntilDoesNotExist(hasText("fixtures"))
        waitFor(hasText("speedrun"))

        rule.onNode(field).performTextInput("fix")
        val suggestion = hasContentDescription("Fixture category, Category")
        waitFor(suggestion)
        shot("suggestions")
        checkAccessibility()
        tap(suggestion)
        waitFor(hasContentDescription("Fixture fan, @fixture-fan · 3 uppies, Clips speedruns."))
        waitFor(hasText("1 result"))
        waitFor(hasText("Creators") and isHeading())
        shot("search results")
        checkAccessibility()

        tap(hasText("Save search"))
        waitFor(hasText("Name (optional)"))
        shot("name search")
        checkAccessibility()
        rule.onNode(hasText("Name (optional)") and hasSetTextAction()).performTextInput("Fixture finds")
        tap(hasText("Save"))
        waitFor(hasText("Remove saved search"))
        tap(hasContentDescription("Sort: Relevance"))
        tap(hasText("Recent"))
        tap(hasText("Filters"))
        openRow("Time")
        tap(hasText("Past week"))
        waitFor(hasContentDescription("Time, Past week"))
        shot("search filters")
        checkAccessibility()
        tap(hasText("Done"))
        waitFor(hasText("Filters (1)"))
        rule.waitUntil { api.requests.last().queryParameter("date_from") != null }
        assertEquals("recent", api.requests.last().queryParameter("sort"))

        tap(hasContentDescription("Clear search"))
        val saved = hasContentDescription("Fixture finds, “Fixture category”")
        waitFor(saved)
        shot("saved searches")
        checkAccessibility()
        tap(hasContentDescription("Clear saved searches"))
        waitFor(hasText("Clear saved searches?"))
        shot("clear saved searches")
        checkAccessibility()
        rule.onAllNodes(hasText("Clear all") and hasClickAction()).onLast().performClick()
        rule.waitUntilDoesNotExist(saved)
    }

    @Test
    fun browsesTagsRankingsAndLiveCreators() {
        fun tags(vararg entries: String) = """{"tags": [${entries.joinToString()}]}"""
        val funny = """{"name": "Content: Funny", "slug": "content/funny", "lane": "detected",
            "display_name": "Funny", "usage_count": 3}"""
        val group = """{"name": "Taxonomy: Content", "slug": "content", "lane": "root", "display_name": "Content",
            "child_count": 1"""
        fun playlist(id: Int, title: String) =
            """{"id": "00000000-0000-4000-8000-00000000000$id", "title": "$title", "clip_count": 2}"""
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET tags", 200, tags(funny)),
                Stub("GET tags/tree", 200, tags("$group}")),
                Stub("GET tags/tree", 200, tags("$group, \"children\": [$funny]}")),
                Stub("GET tags/search", 200, tags(funny)),
                Stub(
                    "GET leaderboards/karma", 200,
                    """{"entries": [{"rank": 1, "username": "fixture-fan", "display_name": "Fixture fan", "score": 12},
                    {"rank": 2, "username": "newcomer", "display_name": "Newcomer", "score": 0}]}""",
                ),
                Stub("GET leaderboards/engagement", 200, """{"entries": []}"""),
                Stub(
                    "GET broadcasters/rankings", 200,
                    """{"data": [{"broadcaster_id": "fixture-channel", "broadcaster_name": "Fixture channel",
                    "total_clips": 4, "total_comments": 1, "follower_count": 2, "engagement_score": 9.5}]}""",
                ),
                Stub("GET broadcasters/discover", 200, fixture("creators-populated")),
                Stub(
                    "GET broadcasters/live", 200,
                    """{"data": [{"broadcaster_id": "fixture-live", "user_name": "Fixture streamer",
                    "stream_title": "Testing all night", "viewer_count": 1200}]}""",
                ),
                Stub("GET playlists/today", 200, """{"data": ${playlist(1, "Fixtures of the day")}}"""),
                Stub("GET playlists/featured", 200, """{"data": [${playlist(2, "Picked fixtures")}]}"""),
                Stub("GET playlists/public", 200, """{"data": [], "meta": {"has_next": false}}"""),
            ),
        )
        openTab("Browse")
        waitFor(hasText("Rankings") and isHeading())
        shot("browse")
        checkAccessibility()

        openRow("Tags")
        waitFor(hasText("Trending this week"))
        shot("tags")
        checkAccessibility()
        openRow("Content")
        waitFor(hasContentDescription("Funny, 3 clips"))
        shot("tag group")
        checkAccessibility()
        tap(hasContentDescription("Back"))
        rule.onNode(field).performTextInput("fun")
        waitFor(hasContentDescription("Tag, Funny, 3 clips"))
        rule.waitUntilDoesNotExist(hasText("Trending this week"))
        shot("tag search")
        checkAccessibility()
        tap(hasContentDescription("Back"))

        openRow("Leaderboards")
        waitFor(hasContentDescription("Number 1, Fixture fan, 12 uppies"))
        rule.onNode(hasContentDescription("Newcomer", substring = true)).assertDoesNotExist()
        shot("leaderboard")
        checkAccessibility()
        tap(hasText("Engagement"))
        waitFor(hasText("No rankings yet"))
        tap(hasText("Creators"))
        waitFor(hasContentDescription("Number 1, Fixture channel, Engagement score 9.5 · 4 clips · 1 comment · 2 followers"))
        shot("creator rankings")
        checkAccessibility()
        tap(hasContentDescription("Back"))

        openRow("Creators")
        val live = hasContentDescription("Fixture streamer, 1,200 viewers · Testing all night")
        waitFor(live)
        rule.onNode(live).performScrollTo()
        shot("live creators")
        checkAccessibility()
        tap(hasContentDescription("Back"))

        openRow("Playlists")
        waitFor(hasContentDescription("Fixtures of the day, 2 clips"))
        waitFor(hasContentDescription("Picked fixtures, 2 clips"))
        shot("featured playlists")
        checkAccessibility()
    }

    /** Reads the disposable API. The saved search is removed again; the API keeps no way to clear its history. */
    @Test
    fun findsAndBrowsesLive() {
        val session = launchLive()
        openTab("Search")
        waitFor(hasText("Find a clip"))
        rule.onNode(field).performTextInput("just")
        val suggestion = hasContentDescription("Just Chatting, Tag")
        waitFor(suggestion, 30_000)
        shot("live suggestions")
        tap(suggestion)
        waitFor(hasText("Categories") and isHeading(), 30_000)
        shot("live search")
        tap(hasText("Save search"))
        tap(hasText("Save"))
        tap(hasContentDescription("Clear search"))
        waitFor(hasContentDescription("Just Chatting"), 30_000)
        waitFor(hasText("Trending searches"), 30_000)
        shot("live search start")
        tap(hasContentDescription("Remove saved search Just Chatting"))
        assertNotNull(session.account)

        openTab("Browse")
        openRow("Tags")
        waitFor(hasText("Tag groups"), 30_000)
        rule.waitUntilDoesNotExist(hasContentDescription("Loading tags"), 30_000)
        shot("live tags")
        openRow("Content")
        waitFor(hasText("Content") and isHeading())
        rule.waitUntilDoesNotExist(hasContentDescription("Loading tags"), 30_000)
        waitFor(hasContentDescription("Funny", substring = true), 30_000)
        shot("live tag group")
        repeat(2) { tap(hasContentDescription("Back")) }
        openRow("Leaderboards")
        waitFor(hasContentDescription("Number 1, ", substring = true), 30_000)
        shot("live leaderboard")
        tap(hasText("Creators"))
        waitFor(hasText("No rankings yet"), 30_000)
        tap(hasContentDescription("Back"))
        openRow("Playlists")
        waitFor(hasText("Public playlists"), 30_000)
        shot("live playlists")
    }
}
