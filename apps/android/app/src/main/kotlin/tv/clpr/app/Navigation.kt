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

    fun back() {
        nav.navigateUp()
    }

    /** A double tap opens one screen, not two. */
    fun open(route: Any) = nav.navigate(route) { launchSingleTop = true }

    fun openClip(clip: Clip) {
        opened = clip
        open(ClipRoute(clip.id))
    }

    fun opened(id: String) = opened?.takeIf { it.id == id }
}

/** The screens that every tab can open. Each feature adds its own beside its views. */
fun NavGraphBuilder.sharedScreens(nav: Navigator) {
    val api = nav.api
    composable<ClipRoute> { entry ->
        val id = entry.toRoute<ClipRoute>().id
        ClipScreen(viewModel { ClipModel(id, nav.opened(id), api) }, nav::back, nav::open) { nav.open(CommentsRoute(id)) }
    }
    commentScreens(nav)
    composable<ClipCollection> { entry ->
        val collection = entry.toRoute<ClipCollection>()
        val model = viewModel { PagedListModel(Clip::id) { page: Int? -> api.clips(collection, page ?: 1) } }
        val title = model.title ?: collection.title
        Screen(title, nav::back) { modifier ->
            ClipList(
                model, ListCopy("clips", "No clips here", "$title has no public clips right now."), modifier, nav::openClip,
            )
        }
    }
}
