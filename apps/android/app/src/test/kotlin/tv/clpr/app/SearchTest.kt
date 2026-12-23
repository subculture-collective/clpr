package tv.clpr.app

import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.isActive
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class SearchTest {
    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() = Dispatchers.resetMain()

    private val said = SearchRequest("a fixture", SearchScope.Said)

    private fun List<SearchHit>.clips() = filterIsInstance<SearchHit.Found>().map { it.clip }

    @Test
    fun searchesByTextOrSpokenPhrase() = runBlocking {
        val api = StubApi(200 to fixture("search-populated").replace("\"total_pages\": 1", "\"total_pages\": 2"))
        val page = api.client.search(said, 1)
        assertEquals("A fixture phrase", page.items.clips().single().excerpt?.text)
        assertEquals(2, page.next)
        assertNull(api.client.search(SearchRequest("x"), 2).next)
        assertEquals("a fixture", api.requests[0].queryParameter("said"))
        assertEquals(null, api.requests[0].queryParameter("q"))
        assertEquals("clips", api.requests[0].queryParameter("type"))
        assertEquals("x", api.requests[1].queryParameter("q"))
        assertEquals("all", api.requests[1].queryParameter("type"))
    }

    @Test
    fun listsEveryKindThenPagesThroughTheClips() = runBlocking {
        val body = """{"results": {"clips": null,
            "creators": [{"id": "1", "twitch_id": null, "username": "a", "display_name": "A", "karma_points": 2}],
            "twitch_categories": [{"id": "33214", "name": "Fortnite", "clip_count": 4}],
            "tags": [{"name": "Game: Fortnite", "slug": "game/fortnite", "lane": "category", "usage_count": 4}]},
            "meta": {"total_pages": 3}}"""
        val api = StubApi(200 to body)
        val all = api.client.search(SearchRequest("fort"), 1)
        assertEquals(listOf("creator 1", "category 33214", "tag game/fortnite"), all.items.map { it.key })
        assertEquals("Fortnite", (all.items.last() as SearchHit.Tag).tag.label)
        // With no clips there is nothing more to page through.
        assertNull(all.next)
        assertEquals(2, api.client.search(SearchRequest("fort", type = SearchType.Creators), 1).next)
    }

    @Test
    fun narrowsClipsOnly() = runBlocking {
        val api = StubApi(200 to fixture("search-empty"))
        val narrowed = SearchRequest(
            "x", sort = SearchSort.Popular, age = SearchAge.Week, category = FeedChoice.Named("33214", "Fortnite"),
            language = FeedChoice.Named("lang/en", "English"),
        )
        api.client.search(narrowed, 1)
        api.client.search(narrowed.copy(type = SearchType.Creators), 1)
        val (clips, creators) = api.requests
        assertEquals("popular", clips.queryParameter("sort"))
        assertEquals("33214", clips.queryParameter("twitch_category_id"))
        assertEquals("en", clips.queryParameter("language"))
        assertTrue(clips.queryParameter("date_from")!!.endsWith("Z"))
        assertEquals(setOf("q", "type", "page", "limit"), creators.queryParameterNames)
        assertEquals("Popular · Past week · Fortnite · English", narrowed.summary)
        assertEquals(listOf("Past week", "English"), narrowed.without("Fortnite").filterNames)
    }

    @Test
    fun keepsSavedSearches() {
        var kept = emptyList<SearchRequest>()
        val model = SearchModel(StubApi(200 to fixture("search-empty")).client, save = { kept = it })
        model.edit("one")
        model.submit()
        model.save("  ")
        assertEquals(listOf(SearchRequest("one")), kept)
        assertEquals(kept, json.decodeFromString<List<SearchRequest>>(json.encodeToString(kept)))
        // Typing more doesn't change which search is saved.
        model.edit("one more")
        assertTrue(model.isSaved)
        model.unsave()
        assertTrue(kept.isEmpty())
        // A name doesn't make it a different search.
        model.save(" Mine ")
        assertEquals(listOf(SearchRequest("one", name = "Mine")), kept)
        model.choose(kept.single().unnamed)
        assertTrue(model.isSaved)
    }

    @Test
    fun emphasizesOnlyTheMatches() {
        val clip = runBlocking { StubApi(200 to fixture("search-populated")).client.search(said, 1) }.items.clips().single()
        val excerpt = clip.excerpt!!
        assertEquals(listOf("fixture"), excerpt.spanStyles.map { excerpt.text.substring(it.start, it.end) })
        assertEquals("a b c", clip.copy(transcriptSnippet = "a\uE001 b \uE000c").excerpt?.text)
        assertNull(clip.copy(transcriptSnippet = "").excerpt)
    }

    @Test
    fun aNewSearchCancelsTheLastOne() {
        val model = SearchModel(StubApi(200 to fixture("search-empty")).client)
        model.submit()
        assertNull(model.results)
        model.edit("one")
        model.submit()
        val first = model.results!!
        model.choose(model.request.copy(scope = SearchScope.Said))
        assertFalse(first.viewModelScope.isActive)
        assertNotSame(first, model.results)
        model.edit("")
        assertNull(model.results)
    }

    @Test
    fun ranksOnlyThoseWithPoints() = runBlocking {
        val api = StubApi(
            200 to """{"entries": [{"rank": 1, "username": "a", "display_name": "A", "score": 2000,
                "user_rank": "Regular", "total_comments": 3, "total_votes_cast": 1, "total_clips_submitted": 0},
                {"rank": 2, "username": "b", "display_name": "B", "score": 0}]}""",
            200 to """{"data": [{"broadcaster_id": "9", "broadcaster_name": "C", "total_clips": 1, "total_comments": 2,
                "follower_count": 3, "engagement_score": 4.5}]}""",
        )
        val karma = api.client.ranking(Board.Karma, 1)
        assertEquals(listOf("A" to "Regular · 2,000 uppies"), karma.items.map { it.name to it.detail })
        assertEquals("3 comments · 1 vote", karma.items.single().activity)
        assertNull(karma.next)
        val creators = api.client.ranking(Board.Creators, 1).items.single()
        assertEquals("Engagement score 4.5 · 1 clip · 2 comments · 3 followers", creators.detail)
        assertEquals("9", creators.broadcasterId)
    }

    @Test
    fun addsLiveCreatorsAndTheDaysPlaylist() = runBlocking {
        val playlist = """{"id": "p", "title": "Today", "clip_count": 1}"""
        val api = StubApi(
            listOf(
                Stub(
                    "GET broadcasters/live", 200,
                    """{"data": [{"broadcaster_id": "9", "user_name": "Nine", "viewer_count": 1200, "stream_title": "Hi"}]}""",
                ),
                Stub("GET broadcasters/discover", 200, fixture("creators-populated")),
                Stub("GET playlists/today", 200, """{"data": $playlist}"""),
                Stub("GET playlists/featured", 200, """{"data": [$playlist]}"""),
                Stub("GET playlists/public", 200, """{"data": [], "meta": {"has_next": false}}"""),
            ),
        )
        val live = api.client.creators().single { it.heading == "Live right now" }
        assertEquals("1,200 viewers · Hi", live.liveDetail)
        // A playlist appears once, under the first heading that has it.
        assertEquals(listOf("Playlist of the day"), api.client.playlistListings(1).items.map { it.heading })
    }

    @Test
    fun wordsOfASuggestionLeaveOutTheTagPrefix() {
        assertEquals("Moba", Suggestion("Game: Moba", "tag").words)
        assertEquals("Game: Moba", Suggestion("Game: Moba", "query").words)
    }
}
