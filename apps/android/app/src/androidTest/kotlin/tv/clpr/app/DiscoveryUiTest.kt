package tv.clpr.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Feeds, creator and category pages, tags and collections. */
@OptIn(ExperimentalTestApi::class)
class DiscoveryUiTest : UiTest() {
    private val id = "00000000-0000-4000-8000-000000000001"
    private val fixtureClip = hasContentDescription("Number 1, Native contract fixture", substring = true)
    private val funny = """{"tags": [{"name": "Content: Funny", "slug": "content/funny", "lane": "detected",
        "display_name": "Funny"}]}"""

    @Test
    fun sortsAndFiltersTheFeedAndKeepsTheChoice() {
        val stubs = listOf(
            Stub("GET feeds/clips", 200, feed()), Stub("GET games/trending", 200, fixture("categories-populated")),
            Stub("GET tags", 200, funny),
        )
        val first = StubApi(stubs)
        var api by mutableStateOf(first)
        rule.setContent { key(api) { ClprApp(remember { Session(api.client) }) } }
        tap(hasContentDescription("Sort: Trending · Past day"))
        tap(hasText("Top rated"))
        waitFor(hasContentDescription("Sort: Top rated · Past day"))

        tap(hasText("Filters"))
        openRow("Length")
        tap(hasText("Short, up to 30s"))
        waitFor(hasContentDescription("Length, Short, up to 30s"))
        shot("filters")
        checkAccessibility()
        tap(hasText("Done"))
        waitFor(hasText("Filters (1)"))
        waitFor(fixtureClip)
        shot("filtered feed")
        checkAccessibility()
        assertEquals("sort=top&limit=20&timeframe=day&tag=duration/short", first.requests.last().query)

        // A new app on the same device starts where this one was.
        api = StubApi(stubs)
        waitFor(hasContentDescription("Sort: Top rated · Past day"))
        tap(hasContentDescription("Remove filter: Short, up to 30s"))
        waitFor(hasText("Filters"))
    }

    @Test
    fun asksToSignInForTheFollowingFeed() {
        launch(200 to feed())
        tap(hasText("Following"))
        waitFor(hasText("Clips from creators you follow"))
        shot("following signed out")
        checkAccessibility()
        tap(hasText("Sign in"))
        waitFor(hasText("Continue with Twitch"))
    }

    @Test
    fun leadsFromAnEmptyFollowingFeedToCreators() {
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET feeds/following", 200, """{"success": true, "data": [], "pagination": {"total_pages": 0}}"""),
                Stub("GET broadcasters/discover", 200, fixture("creators-populated")),
            ),
            viewer,
        )
        tap(hasText("Following"))
        waitFor(hasText("Nothing from your follows yet"))
        shot("following empty")
        checkAccessibility()
        tap(hasText("Find creators"))
        waitFor(hasContentDescription("Fixture channel, 1 clip"))
    }

    @Test
    fun followsACreatorWhoIsLive() {
        val api = launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET clips/$id", 200, fixture("clip-detail")),
                Stub(
                    "GET broadcasters/fixture-channel", 200,
                    """{"broadcaster_id": "fixture-channel", "display_name": "Fixture channel", "bio": "Plays fixtures.",
                    "twitch_url": "https://twitch.tv/fixture", "total_clips": 1, "follower_count": 4, "total_views": 42,
                    "is_following": false}""",
                ),
                Stub(
                    "GET broadcasters/fixture-channel/live-status", 200,
                    """{"is_live": true, "viewer_count": 1200, "stream_title": "Testing all night",
                    "game_name": "Fixture category"}""",
                ),
                Stub("GET broadcasters/fixture-channel/clips", 200, """{"data": [], "meta": {"total_pages": 0}}"""),
                Stub("POST broadcasters/fixture-channel/follow", 200, "{}"),
                Stub("DELETE broadcasters/fixture-channel/follow", 500, """{"error": "no"}"""),
            ),
            viewer, fontScale = 1.5f,
        )
        tap(fixtureClip)
        waitFor(hasContentDescription("Creator, Fixture channel"))
        rule.onNodeWithContentDescription("Creator, Fixture channel").performScrollTo()
        tap(hasContentDescription("Creator, Fixture channel"))
        waitFor(hasText("4 followers · 1 clip · 42 views"))
        waitFor(hasText("Live now · 1,200 viewers", substring = true))
        tap(hasText("Follow"))
        waitFor(hasText("5 followers · 1 clip · 42 views"))
        shot("creator")
        checkAccessibility()
        // A failure puts it back and says so.
        tap(hasText("Unfollow"))
        waitFor(hasText("Couldn't unfollow Fixture channel.", substring = true))
        waitFor(hasText("5 followers · 1 clip · 42 views"))
        assertTrue("POST broadcasters/fixture-channel/follow" in api.sent)
    }

    @Test
    fun opensACategoryAndACollection() {
        val list = """{"id": "$id", "name": "Fixture collection", "description": "Put together.", "clip_count": 1,
            "follower_count": 0, "is_following": false, "is_bookmarked": false}"""
        val clips = fixture("clips-populated").replace("\"data\"", "\"clips\"").replace("\"meta\"", "\"has_more\": false, \"unused\"")
        val api = launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET games/trending", 200, fixture("categories-populated")),
                Stub(
                    "GET games/fixture-category", 200,
                    """{"game": {"id": "$id", "twitch_game_id": "fixture-category", "clip_count": 1,
                    "follower_count": 2, "is_following": false}}""",
                ),
                Stub("GET clips", 200, fixture("clips-populated")),
                Stub("POST games/fixture-category/follow", 200, "{}"),
                Stub("GET discovery-lists", 200, "[$list]"), Stub("GET discovery-lists/$id", 200, list),
                Stub("GET discovery-lists/$id/clips", 200, clips),
                Stub("POST discovery-lists/$id/follow", 200, "{}"), Stub("POST discovery-lists/$id/bookmark", 200, "{}"),
            ),
            viewer,
        )
        openTab("Browse")
        openRow("Categories")
        tap(hasContentDescription("Fixture category, 1 recent clip"))
        waitFor(hasText("2 followers · 1 clip"))
        tap(hasText("Follow"))
        waitFor(hasText("3 followers · 1 clip"))
        shot("category")
        checkAccessibility()

        openTab("Browse")
        openRow("Collections")
        val row = hasContentDescription("Fixture collection, 1 clip · Put together.")
        waitFor(row)
        shot("collections")
        checkAccessibility()
        tap(row)
        tap(hasText("Follow"))
        waitFor(hasText("1 clip · 1 follower"))
        tap(hasText("Bookmark"))
        waitFor(hasText("Remove bookmark"))
        shot("collection")
        checkAccessibility()
        assertTrue("POST discovery-lists/$id/bookmark" in api.sent)
    }

    @Test
    fun followsAClipsTagsAndRelatedClips() {
        val other = "00000000-0000-4000-8000-000000000004"
        fun related(name: String) = fixture(name).replace(id, other).replace("Native contract fixture", "A related clip")
        val api = launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET clips/$id", 200, fixture("clip-detail")),
                Stub("GET clips/$id/tags", 200, funny), Stub("GET clips/$id/related", 200, related("clips-populated")),
                Stub("GET clips/$other", 200, related("clip-detail")),
            ),
        )
        tap(fixtureClip)
        val tag = hasContentDescription("Tag, Funny")
        val next = hasContentDescription("A related clip", substring = true)
        waitFor(next)
        rule.onNode(next).performScrollTo()
        shot("clip tags and related")
        checkAccessibility()
        // A related clip opens over this one, not in its place.
        tap(next)
        waitFor(hasText("A related clip") and isHeading())
        tap(hasContentDescription("Back"))
        waitFor(tag)
        rule.onNode(tag).performScrollTo()
        tap(tag)
        waitFor(hasText("Funny") and isHeading())
        waitFor(fixtureClip)
        rule.onNode(fixtureClip).assertIsDisplayed()
        rule.onNodeWithContentDescription("Loading clips").assertDoesNotExist()
        shot("tag")
        checkAccessibility()
        assertEquals("content/funny", api.requests.last().queryParameter("tag"))
    }

    @Test
    fun followsFromTheFeedAndBack() {
        val session = launchLive()
        val api = session.api
        // Trending moves between requests, so follow a clip from a ranking that holds still.
        val clip = runBlocking { api.feed(FeedChoice(sort = FeedChoice.Sort.Popular), null).items.first() }
        val ranked = hasContentDescription("Number 1, ${clip.title}", substring = true)
        val rows = hasContentDescription(", ", substring = true) and hasClickAction()
        waitFor(hasContentDescription("Number 1, ", substring = true), 30_000)
        shot("live feed")
        tap(hasContentDescription("Sort: Trending · Past day"))
        tap(hasText("Most popular"))
        waitFor(ranked, 30_000)
        tap(hasText("Following"))
        waitFor(rows, 30_000)
        shot("live following")
        tap(hasText("All clips"))

        tap(ranked, 30_000)
        val creator = checkNotNull(clip.broadcasterId)
        togglesFollow("Creator, ${clip.broadcasterName}", "live creator") { api.creator(creator).isFollowing }
        val category = checkNotNull(clip.gameId)
        togglesFollow("Category, ${clip.gameName}", "live category") { api.category(category)?.isFollowing == true }

        val tag = hasContentDescription("Tag, ", substring = true)
        waitFor(tag, 30_000)
        rule.onAllNodes(tag).onFirst().performScrollTo()
        shot("live clip extras")
        rule.onAllNodes(tag).onFirst().performScrollTo().performClick()
        waitFor(hasContentDescription("Number 1, ", substring = true), 30_000)
        shot("live tag")
        repeat(2) { tap(hasContentDescription("Back")) }

        openTab("Browse")
        openRow("Collections")
        waitFor(hasText("No collections yet"), 30_000)
        shot("live collections")
    }

    /** Follows or unfollows on the page behind [link], checks that the server kept it, and puts it back. */
    private fun togglesFollow(link: String, name: String, isFollowing: suspend () -> Boolean) {
        val wasFollowing = runBlocking { isFollowing() }
        waitFor(hasContentDescription(link), 30_000)
        rule.onNodeWithContentDescription(link).performScrollTo()
        tap(hasContentDescription(link))
        val before = hasText(if (wasFollowing) "Unfollow" else "Follow")
        val after = hasText(if (wasFollowing) "Follow" else "Unfollow")
        tap(before, 30_000)
        waitFor(after)
        rule.waitUntil(30_000) { runBlocking { isFollowing() } != wasFollowing }
        shot(name)
        tap(after)
        waitFor(before)
        rule.waitUntil(30_000) { runBlocking { isFollowing() } == wasFollowing }
        tap(hasContentDescription("Back"))
    }
}
