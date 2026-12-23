package tv.clpr.app

import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavController
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlinx.serialization.Serializable

@Serializable
data class ClipRoute(val id: String)

/** Moves between screens. */
class Navigator(private val nav: NavController, val api: ApiClient) {
    /** The list's copy of a clip, so its screen doesn't start empty. */
    private var opened: Clip? = null
    private var lineup: List<PlaybackEntry>? = null

    fun back() {
        nav.navigateUp()
    }

    /**
     * Closes the screen that is open now, for something that finishes later. If the person has
     * left it by then, the screen they went to stays.
     */
    fun closer(): () -> Unit {
        val screen = nav.currentBackStackEntry
        return { if (nav.currentBackStackEntry == screen) nav.navigateUp() }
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
    settingsScreens(nav)
    composable<ClipRoute> { entry ->
        val id = entry.toRoute<ClipRoute>().id
        ClipScreen(viewModel { ClipModel(id, nav.opened(id), api) }, nav)
    }
    composable<CountdownRoute> { entry ->
        CountdownScreen(entry.toRoute(), api, nav::back, { nav.open(ClipRoute(it)) }, nav::open)
    }
    commentScreens(nav)
    creatorScreens(nav)
    peopleScreens(nav)
    composable<ClipCollection> { entry ->
        val collection = entry.toRoute<ClipCollection>()
        when (collection.kind) {
            ClipCollection.Kind.Creator ->
                CreatorScreen(collection.id, collection.title, api, nav::back, nav::openClip, nav::open) {
                    ManageButton(collection.id, nav)
                }
            ClipCollection.Kind.Category -> CategoryScreen(collection.id, collection.title, api, nav::back, nav::openClip)
            ClipCollection.Kind.Topic ->
                TopicScreen(collection.id, collection.title, api, nav::back, nav::open, nav::openClip)
            ClipCollection.Kind.ClippedBy -> ClippedByScreen(collection, api, nav::back, nav::openClip)
        }
    }
    libraryScreens(nav)
    discoveryScreens(nav)
    moderationScreens(nav)
}
