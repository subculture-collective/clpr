package tv.clpr.app

import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlinx.serialization.Serializable

@Serializable
data class TagRoute(val slug: String, val label: String)

@Serializable
data class TagGroupRoute(val slug: String, val label: String)

@Serializable
data class CollectionRoute(val id: String, val name: String)

@Serializable
data class CountdownRoute(val day: String, val series: String, val title: String)

/** The creator index, reached from an empty Following feed. */
@Serializable
data object FindCreatorsRoute

fun NavGraphBuilder.discoveryScreens(nav: Navigator) {
    composable<TagRoute> { entry ->
        val tag = entry.toRoute<TagRoute>()
        TagScreen(tag.slug, tag.label, nav.api, nav::back, nav::openClip)
    }
    composable<TagGroupRoute> { entry ->
        val group = entry.toRoute<TagGroupRoute>()
        TagGroupScreen(group.slug, group.label, nav.api, nav::back, nav::open)
    }
    composable<CollectionRoute> { entry ->
        val list = entry.toRoute<CollectionRoute>()
        CollectionScreen(list.id, list.name, nav.api, nav::back, nav::openClip)
    }
    composable<CountdownRoute> { entry ->
        val route = entry.toRoute<CountdownRoute>()
        CountdownScreen(route.title, route.day, route.series, nav.api, nav::back) { nav.open(ClipRoute(it)) }
    }
    composable<FindCreatorsRoute> { SectionScreen(BrowseSection.Creators, nav.api, nav::back, nav::open) {} }
}
