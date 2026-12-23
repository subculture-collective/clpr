package tv.clpr.app

import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavController
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlinx.serialization.Serializable

@Serializable
data class ClipRoute(val id: String)

@Serializable
data class CountdownRoute(val day: String, val series: String, val title: String)

/** Moves between screens. */
class Navigator(private val nav: NavController, val api: ApiClient) {
    /** The list's copy of a clip, so its screen doesn't start empty. */
    private var opened: Clip? = null
    private var lineup: List<PlaybackEntry>? = null

    fun back() {
        nav.navigateUp()
    }

    /** A double tap opens one screen, not two. */
    fun open(route: Any) = nav.navigate(route) { launchSingleTop = true }

    fun openClip(clip: Clip) {
        opened = clip
        // A single top screen would replace the clip that a related one was opened from.
        if (!nav.isShowing(ClipRoute(clip.id))) nav.navigate(ClipRoute(clip.id))
    }

    /** Plays [entries], which are what [route] would load. */
    fun play(route: PlaybackRoute, entries: List<PlaybackEntry>) {
        lineup = entries
        open(route)
    }

    /** The clips that [play] was given, once. */
    fun lineup() = lineup.also { lineup = null }

    fun opened(id: String) = opened?.takeIf { it.id == id }
}

/** The screens that every tab can open. Each feature adds its own beside its views. */
fun NavGraphBuilder.sharedScreens(nav: Navigator) {
    val api = nav.api
    submissionScreens(nav)
    composable<ClipRoute> { entry ->
        val id = entry.toRoute<ClipRoute>().id
        ClipScreen(viewModel { ClipModel(id, nav.opened(id), api) }, nav)
    }
    commentScreens(nav)
    creatorScreens(nav)
    composable<CountdownRoute> { entry ->
        val route = entry.toRoute<CountdownRoute>()
        CountdownScreen(route.title, route.day, route.series, api, nav::back) { nav.open(ClipRoute(it)) }
    }
    peopleScreens(nav)
    composable<ClipCollection> { entry ->
        val collection = entry.toRoute<ClipCollection>()
        when (collection.kind) {
            ClipCollection.Kind.Creator -> CreatorScreen(collection.id, collection.title, api, nav::back, nav::openClip) {
                ManageButton(collection.id, nav)
            }
            ClipCollection.Kind.Category -> CategoryScreen(collection.id, collection.title, api, nav::back, nav::openClip)
            ClipCollection.Kind.Topic -> {
                val model = viewModel { PagedListModel(Clip::id) { page: Int? -> api.clips(collection, page ?: 1) } }
                Screen(collection.title, nav::back) { modifier ->
                    ClipList(
                        model, ListCopy("clips", "No clips here", "${collection.title} has no public clips right now."), modifier,
                        nav::openClip,
                    )
                }
            }
        }
    }
    libraryScreens(nav)
    discoveryScreens(nav)
}
