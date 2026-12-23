package tv.clpr.app

private const val ID = "[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}"
private val page = Regex("https://clpr\\.tv/(?:(clips?|playlists)/($ID)|user/([\\w.-]+)|submissions)(?:[?#].*)?")

/**
 * The route for a page of clpr.tv that the app has too, or null for any other address.
 * Android offers this app the shared ones; see the intent filter in the manifest.
 */
fun routeFor(link: String): Any? {
    val (kind, id, username) = page.matchEntire(link)?.destructured ?: return null
    return when {
        kind == "playlists" -> PlaylistRoute(id, "Playlist")
        kind.isNotEmpty() -> ClipRoute(id)
        username.isNotEmpty() -> UserRoute(username)
        else -> SubmissionsRoute
    }
}
