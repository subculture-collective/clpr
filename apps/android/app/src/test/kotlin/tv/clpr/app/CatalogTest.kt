package tv.clpr.app

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CatalogTest {
    @Test
    fun readsEachCollectionFromItsOwnRoute() = runBlocking {
        val clips = fixture("clips-populated")
        val api = StubApi(200 to clips, 200 to clips, 200 to fixture("topic-clips"), 200 to fixture("playlist-populated"))
        for (kind in listOf("Creator", "Category", "Topic", "Playlist")) {
            val collection = ClipCollection(ClipCollection.Kind.valueOf(kind), "some-id", "Title")
            assertEquals(kind, "Native contract fixture", api.client.clips(collection, 2).items.single().title)
        }
        val (creator, category, topic, playlist) = api.requests
        assertEquals("some-id", creator.queryParameter("broadcaster_id"))
        assertEquals("new", creator.queryParameter("sort"))
        assertEquals("some-id", category.queryParameter("twitch_category_id"))
        assertEquals("/api/v1/categories/some-id/clips", topic.encodedPath)
        assertEquals("/api/v1/playlists/some-id", playlist.encodedPath)
        assertTrue(api.requests.all { it.queryParameter("page") == "2" })
    }

    @Test
    fun countdownsPageByDay() = runBlocking {
        val api = StubApi(200 to fixture("countdowns-populated"))
        val page = api.client.countdowns(null)
        assertEquals("Top 10: Overall", page.items.single().title)
        assertEquals("2026-11-15", page.next)
        api.client.countdowns(page.next)
        assertNull(api.requests[0].queryParameter("before"))
        assertEquals("2026-11-15", api.requests[1].queryParameter("before"))
    }

    @Test
    fun readsNullListsAsEmpty() = runBlocking {
        assertTrue(StubApi(200 to """{"categories": null}""").client.topics().isEmpty())
        assertTrue(StubApi(200 to """{"games": null, "has_more": false}""").client.categories(1).items.isEmpty())
        assertTrue(StubApi(200 to fixture("creators-empty")).client.creators().isEmpty())
    }

    @Test
    fun playlistsSkipMaturePictures() {
        val previews = listOf(Playlist.Preview("mature", true), Playlist.Preview(null, false), Playlist.Preview("ok", false))
        assertEquals("ok", Playlist("id", "Title", null, 3, previews).image)
    }

    @Test
    fun linksToACommentOnTheWebsite() =
        assertEquals("https://clpr.tv/clip/clip-id#comment-some-id", Website.comment("some-id", "clip-id"))
}
