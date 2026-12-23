package tv.clpr.app

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"

class LibraryTest {
    private val clip = json.parseToJsonElement(fixture("clip-detail")).jsonObject["data"]

    @Test
    fun sendsVotesAndSavedClips() = runBlocking {
        val api = StubApi(
            listOf(
                Stub("POST clips/$CLIP/vote", 200, """{"data": {"vote_score": 4, "user_vote": 1}}"""),
                Stub("POST clips/$CLIP/vote", 200, """{"data": {"vote_score": 3, "user_vote": null}}"""),
                Stub(null, 200, "{}"),
            ),
        )
        assertEquals(1, api.client.vote(1, CLIP).userVote)
        assertNull(api.client.vote(0, CLIP).userVote)
        api.client.save(CLIP, true)
        api.client.save(CLIP, false)
        assertEquals(
            listOf(
                """POST clips/$CLIP/vote {"vote":1}""", """POST clips/$CLIP/vote {"vote":0}""",
                "POST clips/$CLIP/favorite", "DELETE clips/$CLIP/favorite",
            ),
            api.sent,
        )
    }

    @Test
    fun readsAQueueWithoutClipsThatAreGone() = runBlocking {
        val items = """{"data": {"items": [{"id": "a", "clip": $clip}, {"id": "b"}], "total": 2}}"""
        assertEquals(listOf("a" to CLIP), StubApi(200 to items).client.queue().map { it.id to it.clip.id })
        assertTrue(StubApi(200 to """{"data": {"items": null, "total": 0}}""").client.queue().isEmpty())
    }

    /** Playing and reordering need every clip, however many pages they fill. */
    @Test
    fun loadsAllClipsOfAPlaylist() = runBlocking {
        val last = fixture("playlist-populated")
        val api = StubApi(200 to last.replace("\"has_next\": false", "\"has_next\": true"), 200 to last)
        val playlist = api.client.playlist("some-id")
        assertEquals(2, playlist.clips?.size)
        assertEquals(PlaylistVisibility.Public, playlist.visibility)
        assertNull(playlist.currentUserPermission)
        assertEquals(listOf("1", "2"), api.requests.map { it.queryParameter("page") })
        assertTrue(StubApi(200 to fixture("playlist-empty")).client.playlist("some-id").clips.isNullOrEmpty())
    }

    @Test
    fun leavesOutAnEmptyCoverLink() = runBlocking {
        val api = StubApi(200 to """{"data": {"id": "some-id", "title": "Mine"}}""")
        assertEquals("Mine", api.client.createPlaylist(PlaylistDraft("Mine", "Good ones")).title)
        assertEquals("""POST playlists {"title":"Mine","description":"Good ones","visibility":"private"}""", api.sent.single())
    }

    /** The API keeps what a change leaves out, so everything is sent. */
    @Test
    fun sendsEveryRuleOfASmartPlaylist() = runBlocking {
        val found = """{"id": "some-id", "name": "Weekly best", "sort": "top", "timeframe": "week", "clip_limit": 10,
            "visibility": "private", "is_active": true, "schedule": "weekly", "retention_days": 30, "tags_logic": "and"}"""
        val api = StubApi(200 to """{"data": [$found]}""", 200 to "{}", 200 to """{"data": null}""")
        val smart = api.client.smartPlaylist("some-id")
        api.client.updateSmartPlaylist("some-id", smart.rules)
        assertEquals(
            """PUT playlist-scripts/some-id {"name":"Weekly best","description":"","sort":"top","timeframe":"week",""" +
                """"clip_limit":10,"visibility":"private","is_active":true,"schedule":"weekly","retention_days":30,""" +
                """"title_template":""}""",
            api.sent.last(),
        )
        assertTrue(api.client.smartPlaylists().isEmpty())
    }

    @Test
    fun readsHistory() = runBlocking {
        val entry = """{"id": "a", "progress_percent": 16.6, "completed": false, "watched_at": "2026-11-16T12:00:00Z", "clip": $clip}"""
        val gone = """{"id": "b", "progress_percent": 5, "completed": false, "watched_at": "2026-11-16T12:00:00Z"}"""
        val api = StubApi(
            200 to """{"history": [$entry, $gone], "has_more": true}""",
            200 to """{"history": [], "has_more": false}""",
        )
        val found = api.client.history(HistoryFilter.Unfinished, 0)
        assertEquals(listOf("16 percent watched"), found.items.map { it.progress })
        assertNull(api.client.history(HistoryFilter.Unfinished, found.next!!).next)
        assertEquals("filter=in-progress&limit=50&offset=50", api.requests.last().query)
    }

    @Test
    fun movesRows() {
        val rows = listOf("a", "b", "c")
        assertEquals(listOf("b", "c", "a"), rows.moved(0, 2))
        assertEquals(listOf("c", "a", "b"), rows.moved(2, 0))
        assertEquals(rows, rows.moved(0, -1))
    }
}
