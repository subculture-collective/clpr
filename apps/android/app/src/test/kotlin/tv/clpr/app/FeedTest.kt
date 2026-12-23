package tv.clpr.app

import kotlin.time.Duration.Companion.seconds
import kotlin.time.Instant
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedTest {
    private val more = feed().replace("\"has_more\": false", "\"has_more\": true, \"cursor\": \"next-page\"")

    @Test
    fun asksTheFeedByCursor() = runBlocking {
        val api = StubApi(200 to more)
        val page = api.client.feed(FeedChoice(), null)
        assertEquals("Native contract fixture", page.items.single().title)
        assertEquals("next-page", page.next)
        assertEquals("feeds/clips?sort=trending&limit=20&timeframe=day", api.sentLast())
        api.client.feed(FeedChoice(sort = FeedChoice.Sort.New), page.next)
        assertEquals("feeds/clips?sort=new&limit=20&cursor=next-page", api.sentLast())
    }

    @Test
    fun filtersByOneTagThroughTheFeed() = runBlocking {
        val api = StubApi(200 to feed())
        val choice = FeedChoice(
            sort = FeedChoice.Sort.Rising,
            category = FeedChoice.Named("509658", "Just Chatting"), length = FeedChoice.lengths[0],
        )
        api.client.feed(choice, null)
        assertEquals("feeds/clips?sort=rising&limit=20&twitch_category_id=509658&tag=duration/short", api.sentLast())
    }

    @Test
    fun asksTheClipListForSeveralTags() = runBlocking {
        val api = StubApi(200 to fixture("clips-populated"))
        val choice = FeedChoice(
            sort = FeedChoice.Sort.Popular, tag = FeedChoice.Named("community/funny", "Funny"),
            length = FeedChoice.lengths[0], language = FeedChoice.Named("lang/en", "English"),
        )
        assertNull(api.client.feed(choice, "2").next)
        assertEquals(
            "clips?sort=popular&limit=20&page=2&tag=community/funny&language=en&exclude_tags=duration/medium,duration/long",
            api.sentLast(),
        )
    }

    @Test
    fun startsAgainWhenTheRankingWasRebuilt() = runBlocking {
        val api = StubApi(
            409 to """{"code": "RANKING_REFRESH_REQUIRED", "error": "Refresh the feed to continue"}""", 200 to feed(),
        )
        assertEquals(1, api.client.feed(FeedChoice(), "old").items.size)
        assertEquals("feeds/clips?sort=trending&limit=20&timeframe=day", api.sentLast())
    }

    @Test
    fun picksTheTopClipOfTheDayForTheHomeScreen() = runBlocking {
        val body = json.parseToJsonElement(feed()).jsonObject
        val clip = body.getValue("clips").jsonArray.single().jsonObject
        val mature = JsonObject(clip + ("is_nsfw" to JsonPrimitive(true)) + ("title" to JsonPrimitive("Mature")))
        fun answer(vararg clips: JsonObject) = 200 to "${JsonObject(body + ("clips" to JsonArray(clips.toList())))}"
        val api = StubApi(answer(mature, clip), answer(mature))
        assertEquals("Native contract fixture", api.client.topClipToday()?.title)
        assertEquals("feeds/clips?sort=top&limit=20&timeframe=day", api.sentLast())
        assertNull(api.client.topClipToday())
    }

    @Test
    fun leavesOutMatureClipsWhenAsked() = runBlocking {
        val mature = feed().replace("\"is_nsfw\": false", "\"is_nsfw\": true")
        assertTrue(StubApi(200 to mature).client.feed(FeedChoice(hidesMature = true), null).items.isEmpty())
        assertEquals(1, StubApi(200 to mature).client.feed(FeedChoice(), null).items.size)
    }

    @Test
    fun keepsTheChoiceAndNamesItsFilters() {
        val choice = FeedChoice(
            sort = FeedChoice.Sort.Top, timeframe = FeedChoice.Timeframe.Month,
            category = FeedChoice.Named("1", "IRL"), hidesMature = true,
        )
        assertEquals(choice, json.decodeFromString<FeedChoice>(json.encodeToString(choice)))
        assertEquals("Top rated · Past month", choice.sortSummary)
        assertEquals(listOf("IRL", "No mature clips"), choice.filterNames)
        assertEquals(listOf("No mature clips"), choice.without("IRL").filterNames)
        assertTrue(choice.withoutFilters().filterNames.isEmpty())
        assertEquals(FeedChoice.Sort.Top, choice.withoutFilters().sort)
    }

    @Test
    fun pagesFollowedClips() = runBlocking {
        val api = StubApi(200 to """{"success": true, "data": null, "pagination": {"total_pages": 2}}""")
        val page = api.client.followingFeed(1)
        assertTrue(page.items.isEmpty())
        assertEquals("2", page.next)
        assertEquals("feeds/following?page=1&limit=20", api.sentLast())
    }

    @Test
    fun namesTagsAsPeopleReadThem() = runBlocking {
        val tags = """{"tags": [
            {"name": "Game: IRL", "slug": "game/irl", "lane": "category"}, {"name": "irl", "slug": "community/irl"},
            {"name": "Language: English", "slug": "lang/en"},
            {"name": "Short", "slug": "duration/short", "display_name": "Short (0-30s)"}]}"""
        assertEquals(listOf("IRL"), StubApi(listOf(Stub("GET clips/id/tags", 200, tags))).client.tagsOfClip("id").map { it.label })
        assertEquals(listOf("IRL", "irl", "English", "Short (0-30s)"), StubApi(200 to tags).client.popularTags().map { it.label })
    }

    @Test
    fun saysWhenNoCategoryIsFound() = runBlocking {
        val game = """{"game": {"id": "found", "twitch_game_id": "fixture-category", "clip_count": 3,
            "follower_count": 1, "is_following": true}}"""
        val api = StubApi(200 to game)
        assertTrue(api.client.category("fixture-category")!!.isFollowing)
        assertEquals("/api/v1/games/fixture-category", api.requests.single().encodedPath)
        assertNull(StubApi(404 to """{"error": "Game not found"}""").client.category("other"))
    }

    @Test
    fun readsCollections() = runBlocking {
        assertTrue(StubApi(200 to "null").client.discoveryLists(0).items.isEmpty())
        val clips = fixture("clips-populated")
            .replace("\"data\"", "\"clips\"").replace("\"meta\"", "\"has_more\": true, \"unused\"")
        assertEquals(21, StubApi(200 to clips).client.listClips("id", 20).next)
    }

    @Test
    fun readsCreatorClipsAndLiveStatus() = runBlocking {
        val api = StubApi(200 to """{"data": [], "meta": {"total_pages": 2}}""")
        assertEquals(2, api.client.creatorClips("7", CreatorSort.Popular, 1).next)
        assertEquals("broadcasters/7/clips?sort=popular&page=1&limit=20", api.sentLast())
        val start = Instant.fromEpochSeconds(0)
        val live = LiveStatus(true, null, null, 1, start)
        assertEquals("Live now · 1 viewer · 1 hr, 5 min", live.summary(start + 3900.seconds))
    }

    private fun StubApi.sentLast() = requests.last().let { "${it.encodedPath.removePrefix("/api/v1/")}?${it.query}" }
}
