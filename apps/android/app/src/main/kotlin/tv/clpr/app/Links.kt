package tv.clpr.app

private val sharedLink =
    Regex("https://clpr\\.tv/(clip|clips|playlists)/([0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})(?:[?#].*)?")

/**
 * The route for a link shared from clpr.tv, or null for any other address.
 * Android offers this app the same links; see the intent filter in the manifest.
 */
fun routeFor(link: String): Any? {
    val (kind, id) = sharedLink.matchEntire(link)?.destructured ?: return null
    // The list replaces this title with the playlist's own once it loads.
    return if (kind == "playlists") ClipCollection(ClipCollection.Kind.Playlist, id, "Playlist") else ClipRoute(id)
}
