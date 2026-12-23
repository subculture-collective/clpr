package tv.clpr.app

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDisplayed
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isNotSelected
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performScrollTo
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertTrue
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
    fun showsWhatAClipIsAndActsOnItFromItsRow() {
        val marked = feed().replace("\"favorite_count\": 0,", "\"favorite_count\": 3,").replace(
            "\"is_featured\": false",
            "\"is_featured\": true, \"watch_progress\": {\"progress_percent\": 100, \"completed\": true}",
        )
        val api = launch(
            listOf(
                Stub("GET feeds/clips", 200, marked), Stub("GET auth/me", 200, VIEWER_JSON), tags,
                Stub("POST $CLIP/vote", 200, """{"success": true, "data": {"vote_score": 4, "user_vote": 1}}"""),
                Stub("POST $CLIP/favorite", 200, "{}"),
            ),
            account = viewer,
        )
        waitFor(
            hasContentDescription(
                "Number 1, Native contract fixture, Fixture channel, Fixture category, Featured, Watched, ",
                substring = true,
            ),
        )
        waitFor(hasContentDescription("Tags: Funny, Clutch", substring = true))
        tap(hasContentDescription("Vote up, Native contract fixture"))
        waitFor(hasContentDescription("Vote up, Native contract fixture") and hasStateDescription("4 points") and isSelected())
        waitFor(hasStateDescription("3 saves"))
        tap(hasContentDescription("Save clip, Native contract fixture"))
        waitFor(hasContentDescription("Remove from saved clips, Native contract fixture") and hasStateDescription("4 saves"))
        shot("clip row")
        checkAccessibility()
        assertTrue("POST $CLIP/favorite" in api.sent)
    }

    /** Uses the disposable API, and undoes both so the account is left as it was. */
    @Test
    fun votesAndSavesFromARowLive() {
        launchLive()
        val save = hasContentDescription("Save clip, ", substring = true)
        waitFor(save, 30_000)
        val title = rule.onAllNodes(save).onFirst().fetchSemanticsNode()
            .config[SemanticsProperties.ContentDescription].single().removePrefix("Save clip, ")
        tap(hasContentDescription("Save clip, $title"))
        val saved = hasContentDescription("Remove from saved clips, $title")
        waitFor(saved, 10_000)
        val up = hasContentDescription("Vote up, $title")
        val wasUp = rule.onNode(up and isSelected()).isDisplayed()
        tap(up)
        waitFor(if (wasUp) up and isNotSelected() else up and isSelected(), 10_000)
        shot("live row")
        tap(up)
        waitFor(if (wasUp) up and isSelected() else up and isNotSelected(), 10_000)
        tap(saved)
        waitFor(hasContentDescription("Save clip, $title"), 10_000)
    }

    @Test
    fun asksToSignInFromARow() {
        launch(listOf(Stub("GET feeds/clips", 200, feed()), tags))
        tap(hasContentDescription("Vote up, Native contract fixture"))
        waitFor(hasText("Sign in to vote."))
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

    @Test
    fun showsWhereAClipPlacedAndWhereItCameFrom() {
        val declared = "\"creator_name\": \"Fixture creator\", " + """"source_metadata": {"archive_provenance": {
            "archive": {"name": "Fixture archive"},
            "passage": {"url": "https://archive.test/passage", "start_ms": 62500, "end_ms": 92000}}}"""
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()),
                Stub(
                    "GET $CLIP", 200,
                    fixture("clip-detail").replace("\"creator_name\": \"Fixture creator\"", declared)
                        .replace("\"favorite_count\": 0", "\"favorite_count\": 3"),
                ),
                places,
                Stub("GET countdowns/2026-11-16/overall", 200, fixture("countdown-detail")),
            ),
        )
        tap(hasContentDescription("Number 1, Native contract fixture, ", substring = true))
        val place = hasText("#2 · Overall · Nov 16, 2026")
        waitFor(place)
        waitFor(hasStateDescription("3 saves"))
        rule.onNode(hasText("Source: Fixture archive passage, 1:02.5–1:32.0")).performScrollTo()
        shot("clip places and source")
        checkAccessibility()
        rule.onNode(place).performScrollTo()
        tap(place)
        waitFor(hasText("Play countdown"))
    }

    @Test
    fun showsWhereACreatorStands() {
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()),
                Stub("GET $CLIP", 200, fixture("clip-detail")),
                Stub(
                    "GET broadcasters/fixture-channel", 200,
                    """{"broadcaster_id": "fixture-channel", "display_name": "Fixture channel", "total_clips": 1,
                    "follower_count": 4, "total_views": 42, "is_following": false, "avg_vote_score": 3.5}""",
                ),
                Stub("GET broadcasters/fixture-channel/clips", 200, fixture("clips-populated")),
                Stub(
                    "GET broadcasters/rankings", 200,
                    """{"data": [{"broadcaster_id": "another", "engagement_score": 20},
                    {"broadcaster_id": "fixture-channel", "engagement_score": 9.5}]}""",
                ),
                places,
            ),
        )
        tap(hasContentDescription("Number 1, Native contract fixture, ", substring = true))
        val creator = hasContentDescription("Creator, Fixture channel")
        waitFor(creator)
        rule.onNode(creator).performScrollTo()
        tap(creator)
        waitFor(hasText("Average score 3.5 · Engagement score 9.5 · Rank #2"))
        waitFor(hasText("#2 · Overall · Nov 16, 2026"))
        shot("creator standing")
        checkAccessibility()
    }

    @Test
    fun pointsOutYourOwnPlaceInTheRankings() {
        launch(
            listOf(
                Stub("GET feeds/clips", 200, feed()), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub(
                    "GET leaderboards/karma", 200,
                    """{"entries": [{"rank": 1, "user_id": "00000000-0000-4000-8000-000000000009", "username": "viewer",
                    "display_name": "Fixture viewer", "score": 12, "user_rank": "Member", "total_comments": 3,
                    "total_clips_submitted": 1}]}""",
                ),
            ),
            account = viewer,
        )
        openTab("Browse")
        openRow("Leaderboards")
        waitFor(hasContentDescription("Number 1, Fixture viewer, You · Member · 12 uppies, 3 comments · 1 clip"))
        shot("your place")
        checkAccessibility()
    }

    @Test
    fun saysTrendingHasNoAllTime() {
        launch(listOf(Stub("GET feeds/clips", 200, feed())))
        tap(hasContentDescription("Sort: Trending · Past day"))
        tap(hasText("Since tracking began"))
        waitFor(hasContentDescription("Sort: Trending · Since tracking began"))
    }

    private val places = Stub(
        "GET countdowns/featured", 200,
        listOf("overall", "games", "irl", "music").joinToString(",", """{"data": [""", "]}") { slug ->
            """{"edition_date": "2026-11-16", "series_slug": "$slug", "position": 2,
            "series_name": "${slug.replaceFirstChar(Char::uppercase)}",
            "clip_id": "00000000-0000-4000-8000-000000000001"}"""
        },
    )

    private val tags = Stub(
        "GET $CLIP/tags", 200,
        """{"tags": [{"name": "Fixture category", "slug": "game", "usage_count": 9},
            {"name": "Clutch", "slug": "clutch", "usage_count": 2}, {"name": "Funny", "slug": "funny", "usage_count": 5},
            {"name": "Rare", "slug": "rare", "usage_count": 1}]}""",
    )

    private companion object {
        const val CLIP = "clips/00000000-0000-4000-8000-000000000001"
        const val CATEGORY_JSON = """{"game": {"id": "00000000-0000-4000-8000-000000000002",
            "twitch_game_id": "fixture-category", "clip_count": 1, "follower_count": 2, "is_following": false}}"""
    }
}
