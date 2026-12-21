package tv.clpr.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LinksTest {
    private val id = "00000000-0000-4000-8000-00000000000a"

    @Test
    fun opensSharedClipsAndPlaylists() {
        assertEquals(ClipRoute(id), routeFor("https://clpr.tv/clip/$id"))
        assertEquals(ClipRoute(id), routeFor("https://clpr.tv/clips/$id?utm_source=share#comments"))
        assertEquals(ClipCollection(ClipCollection.Kind.Playlist, id, "Playlist"), routeFor("https://clpr.tv/playlists/$id"))
    }

    @Test
    fun ignoresEveryOtherAddress() {
        for (link in listOf(
            "http://clpr.tv/clip/$id", "https://clpr.tv.example.com/clip/$id", "https://clpr.tv@example.com/clip/$id",
            "https://example.com/?u=https://clpr.tv/clip/$id", "https://clpr.tv:8443/clip/$id", "clpr://clip/$id",
            "https://clpr.tv/clip/some-slug", "https://clpr.tv/clip/$id/../../admin", "https://clpr.tv/clip/$id/",
            "https://clpr.tv/playlists/discover", "https://clpr.tv/playlists/$id/theatre", "https://clpr.tv/", "",
        )) assertNull(link, routeFor(link))
    }
}
