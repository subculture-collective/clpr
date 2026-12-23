package tv.clpr.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LinksTest {
    private val id = "00000000-0000-4000-8000-00000000000a"

    @Test
    fun opensPagesTheAppHas() {
        assertEquals(ClipRoute(id), routeFor("https://clpr.tv/clip/$id"))
        assertEquals(ClipRoute(id), routeFor("https://clpr.tv/clips/$id?utm_source=share#comments"))
        assertEquals(PlaylistRoute(id, "Playlist"), routeFor("https://clpr.tv/playlists/$id"))
        assertEquals(UserRoute("mobile-friend"), routeFor("https://clpr.tv/user/mobile-friend"))
        assertEquals(SubmissionsRoute, routeFor("https://clpr.tv/submissions"))
        assertEquals(SubmitRoute(), routeFor("https://clpr.tv/submit"))
        assertEquals(LibraryRoute(LibraryPart.Saved), routeFor("https://clpr.tv/favorites"))
        assertEquals(Tab.Search, routeFor("https://clpr.tv/search"))
        assertEquals(TagRoute("game/call-of-duty", "Call of duty"), routeFor("https://clpr.tv/tags/game%2Fcall-of-duty"))
        assertEquals(TagRoute("content/funny", "Funny"), routeFor("https://clpr.tv/tag/content/funny?sort=top"))
        assertEquals(ClipCollection(ClipCollection.Kind.Topic, "fps", "Fps"), routeFor("https://clpr.tv/topics/fps"))
        assertEquals(ClipCollection(ClipCollection.Kind.Creator, "44", "Creator"), routeFor("https://clpr.tv/broadcaster/44"))
        assertEquals(CollectionRoute(id, "Collection"), routeFor("https://clpr.tv/discover/lists/$id"))
        assertEquals(CountdownRoute("2026-12-22", "overall", "Overall"), routeFor("https://clpr.tv/countdowns/2026-12-22/overall"))
    }

    @Test
    fun ignoresEveryOtherAddress() {
        for (link in listOf(
            "http://clpr.tv/clip/$id", "https://clpr.tv.example.com/clip/$id", "https://clpr.tv@example.com/clip/$id",
            "https://example.com/?u=https://clpr.tv/clip/$id", "https://clpr.tv:8443/clip/$id", "clpr://clip/$id",
            "https://clpr.tv/clip/some-slug", "https://clpr.tv/clip/$id/../../admin", "https://clpr.tv/clip/$id/",
            "https://clpr.tv/playlists/discover", "https://clpr.tv/playlists/$id/theatre", "https://clpr.tv/", "",
            "https://clpr.tv/user/", "https://clpr.tv/user/a/b", "https://clpr.tv/submissions/1",
            "https://clpr.tv/tags", "https://clpr.tv/tags/../admin", "https://clpr.tv/topics", "https://clpr.tv/discover/lists",
            "https://clpr.tv/broadcaster/some-name", "https://clpr.tv/creator/44/dashboard", "https://clpr.tv/countdowns/latest/overall",
        )) assertNull(link, routeFor(link))
    }
}
