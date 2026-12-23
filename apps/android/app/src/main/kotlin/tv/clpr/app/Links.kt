package tv.clpr.app

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import androidx.core.net.toUri
import java.net.URLDecoder

private const val ID = "[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"

/** Each kind of address, and the route it leads to. Every slug is lower case, as the website makes them. */
private val pages: List<Pair<Regex, (List<String>) -> Any>> = listOf(
    Regex("clips?/($ID)") to { (id) -> ClipRoute(id) },
    Regex("playlists/($ID)") to { (id) -> PlaylistRoute(id, "Playlist") },
    Regex("user/([\\w.-]+)") to { (name) -> UserRoute(name) },
    Regex("submissions") to { SubmissionsRoute },
    Regex("submit") to { SubmitRoute() },
    Regex("favorites") to { LibraryRoute(LibraryPart.Saved) },
    Regex("search") to { Tab.Search },
    Regex("broadcaster/(\\d+)") to { (id) -> ClipCollection(ClipCollection.Kind.Creator, id, "Creator") },
    Regex("(?:topics|category)/([a-z0-9-]+)") to { (slug) -> ClipCollection(ClipCollection.Kind.Topic, slug, slug.asTitle()) },
    // A tag's slug has a slash in it, which the website writes either way.
    Regex("tags?/([a-z0-9-]+(?:(?:/|%2[Ff])[a-z0-9-]+)*)") to { (path) ->
        URLDecoder.decode(path, "UTF-8").let { TagRoute(it, it.substringAfterLast('/').asTitle()) }
    },
    Regex("discover/lists/($ID)") to { (id) -> CollectionRoute(id, "Collection") },
    Regex("countdowns/(\\d{4}-\\d{2}-\\d{2})/([a-z0-9-]+)") to { (day, series) -> CountdownRoute(day, series, series.asTitle()) },
)

/** "fps-games" as "Fps games", until the page itself says what it is called. */
private fun String.asTitle() = replace('-', ' ').replaceFirstChar(Char::uppercase)

/**
 * The route for a page of clpr.tv that the app has too, or null for any other address.
 * Android offers this app the shared ones; see the intent filter in the manifest.
 */
fun routeFor(link: String): Any? {
    val path = Regex("https://clpr\\.tv/([^?#]+)(?:[?#].*)?").matchEntire(link)?.groupValues?.get(1) ?: return null
    return pages.firstNotNullOfOrNull { (page, route) -> page.matchEntire(path)?.let { route(it.groupValues.drop(1)) } }
}

/** For a page of clpr.tv that Android sent here but only the website has. Opening it as a link would lead straight back. */
fun Context.openInBrowser(link: String) {
    if (!link.startsWith("https://clpr.tv/")) return
    val browser = Intent.makeMainSelectorActivity(Intent.ACTION_MAIN, Intent.CATEGORY_APP_BROWSER)
    try {
        startActivity(browser.setData(link.toUri()).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    } catch (_: ActivityNotFoundException) {
    }
}
