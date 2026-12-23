package tv.clpr.app

import kotlin.time.Instant
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CardTest {
    @Test
    fun saysHowFarAWatchGot() {
        fun watched(seconds: Int, length: Int) =
            WatchedClip("id", null, 16.6, false, Instant.parse("2026-11-16T12:00:00Z"), seconds, length).progress
        assertEquals("0:05 of 1:30 · 16 percent watched", watched(5, 90))
        assertEquals("16 percent watched", watched(5, 0))
    }

    @Test
    fun keepsWhatWasDoneToAClipAndAsksForItsRowsTagsOnce() = runBlocking {
        val body = fixture("clips-populated").replace(
            "\"is_featured\": false",
            "\"is_featured\": true, \"watch_progress\": {\"progress_percent\": 40, \"completed\": false}",
        )
        val clip = StubApi(200 to body).client.clips(ClipCollection(ClipCollection.Kind.Creator, "1", "Creator"), 1)
            .items.first()
        assertTrue(clip.isFeatured)
        assertEquals(0, clip.favoriteCount)
        assertEquals(40.0, clip.watchProgress?.progressPercent)

        val tags = """{"tags": [{"name": "Funny", "slug": "funny"}]}"""
        val api = StubApi(listOf(Stub("GET clips/${clip.id}/tags", 200, tags)))
        val session = Session(api.client, CoroutineScope(Dispatchers.Unconfined))
        session.keep(clip.copy(voteScore = 4, userVote = 1))
        assertEquals(4, session.current(clip).voteScore)
        assertEquals(1, session.current(clip).userVote)
        repeat(2) { assertEquals(listOf("Funny"), session.tagsForRow(clip.id).map { it.label }) }
        assertEquals(1, api.requests.size)
    }

    @Test
    fun gathersACountdownsClipsFromTheLowestRankUp() = runBlocking {
        val ranked = listOf(2 to "a", 7 to "b", 5 to "gone").joinToString {
            """{"position": ${it.first}, "clip_id": "${it.second}", "title": "Ranked", "broadcaster_name": "Channel"}"""
        }
        val detail = fixture("clip-detail")
        val api = StubApi(
            listOf(
                Stub(
                    "GET countdowns/2026-11-16/overall", 200,
                    """{"data": {"edition_date": "2026-11-16", "series_slug": "overall", "series_name": "Overall",
                    "size": 10, "clips": [$ranked]}}""",
                ),
                Stub("GET clips/a", 200, detail),
                Stub("GET clips/b", 200, detail.replace("8000-000000000001", "8000-000000000002")),
                Stub("GET clips/gone", 404, "{}"),
            ),
        )
        assertEquals(
            listOf("2", "1"), api.client.countdownClips("2026-11-16", "overall").map { it.id.takeLast(1) },
        )
    }

    @Test
    fun ordersATopicAndListsItsCategories() = runBlocking {
        val clips = fixture("topic-clips")
        val api = StubApi(200 to clips, 200 to clips, 200 to """{"games": null, "has_more": false}""")
        api.client.topicClips("fixture-topic", CategorySort.Top, FeedChoice.Timeframe.All, 2)
        api.client.topicClips("fixture-topic", CategorySort.New, FeedChoice.Timeframe.Week, 1)
        assertTrue(api.client.topicGames("fixture-topic").isEmpty())
        assertEquals(
            listOf("sort=top&page=2&limit=25&timeframe=all", "sort=new&page=1&limit=25", "limit=10"),
            api.requests.map { it.query },
        )
        assertEquals("/api/v1/categories/fixture-topic/games", api.requests.last().encodedPath)
    }
}
