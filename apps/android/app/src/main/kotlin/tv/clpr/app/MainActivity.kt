package tv.clpr.app

import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavController
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.navigation
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import kotlinx.serialization.Serializable

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val bars = SystemBarStyle.dark(Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        setContent { ClprApp(api) }
    }

    private companion object {
        val api by lazy(ApiClient::live)
    }
}

@Serializable
private data object HotTab

@Serializable
private data object BrowseTab

@Serializable
private data object SearchTab

private enum class Tab(val route: Any, val label: String, @param:DrawableRes val icon: Int) {
    Hot(HotTab, "Hot", R.drawable.ic_hot),
    Browse(BrowseTab, "Browse", R.drawable.ic_browse),
    Search(SearchTab, "Search", R.drawable.ic_search),
}

@Serializable
private data object Feed

@Serializable
private data object Browse

@Serializable
private data class SectionRoute(val section: BrowseSection)

@Serializable
private data class CountdownRoute(val day: String, val series: String, val title: String)

@Serializable
private data object Help

@Serializable
private data object Search

@Serializable
private data class ClipRoute(val id: String)

@Composable
fun ClprApp(api: ApiClient) = Theme {
    val nav = rememberNavController()
    val destination = nav.currentBackStackEntryAsState().value?.destination
    val showsTabs = destination?.hasRoute<ClipRoute>() == false
    // The list's copy of the clip, so its screen doesn't start empty.
    var opened by remember { mutableStateOf<Clip?>(null) }

    // A double tap opens one screen, not two.
    fun open(route: Any) = nav.navigate(route) { launchSingleTop = true }

    fun openClip(clip: Clip) {
        opened = clip
        open(ClipRoute(clip.id))
    }

    /** The screens that every tab can open. */
    fun NavGraphBuilder.sharedScreens() {
        composable<ClipRoute> { entry ->
            val id = entry.toRoute<ClipRoute>().id
            ClipScreen(viewModel { ClipModel(id, opened?.takeIf { it.id == id }, api) }, nav::navigateUp, ::open)
        }
        composable<ClipCollection> { entry ->
            val collection = entry.toRoute<ClipCollection>()
            Screen(collection.title, nav::navigateUp) { modifier ->
                ClipList("No clips here", "${collection.title} has no public clips right now.", modifier, ::openClip) {
                    api.clips(collection, it)
                }
            }
        }
    }

    Column {
        // The tab bar covers the system's navigation area when it is there.
        val insets = if (showsTabs) Modifier.consumeWindowInsets(WindowInsets.navigationBars) else Modifier
        NavHost(nav, startDestination = HotTab, modifier = Modifier.weight(1f).then(insets)) {
            navigation<HotTab>(startDestination = Feed) {
                composable<Feed> {
                    Screen("Hot clips") { modifier ->
                        ClipList("No clips yet", "Pull down to check again.", modifier, ::openClip, showsRanks = true) {
                            api.clips(it)
                        }
                    }
                }
                sharedScreens()
            }
            navigation<BrowseTab>(startDestination = Browse) {
                composable<Browse> { BrowseScreen({ open(SectionRoute(it)) }, onHelp = { open(Help) }) }
                composable<Help> { HelpScreen(nav::navigateUp) }
                composable<SectionRoute> { entry ->
                    SectionScreen(entry.toRoute<SectionRoute>().section, api, nav::navigateUp, ::open) {
                        open(CountdownRoute(it.editionDate, it.seriesSlug, it.title))
                    }
                }
                composable<CountdownRoute> { entry ->
                    val route = entry.toRoute<CountdownRoute>()
                    CountdownScreen(route.title, route.day, route.series, api, nav::navigateUp) { open(ClipRoute(it)) }
                }
                sharedScreens()
            }
            navigation<SearchTab>(startDestination = Search) {
                composable<Search> { SearchScreen(viewModel { SearchModel(api) }, ::openClip) }
                sharedScreens()
            }
        }
        if (showsTabs) {
            NavigationBar(containerColor = Theme.surface) {
                Tab.entries.forEach { tab ->
                    NavigationBarItem(
                        selected = destination.hierarchy.any { it.hasRoute(tab.route::class) },
                        onClick = { nav.switchTo(tab) },
                        icon = { Icon(painterResource(tab.icon), contentDescription = null) },
                        label = { Text(tab.label, style = Theme.body) },
                        colors = NavigationBarItemDefaults.colors(
                            selectedIconColor = Theme.background, indicatorColor = Theme.link,
                            selectedTextColor = Theme.link,
                        ),
                    )
                }
            }
        }
    }
}

/** Each tab keeps its own screens. Tapping the current tab returns to its first screen. */
private fun NavController.switchTo(tab: Tab) {
    val isCurrent = currentDestination?.hierarchy?.any { it.hasRoute(tab.route::class) } == true
    if (isCurrent) {
        val first = currentDestination?.parent?.findStartDestination() ?: return
        popBackStack(first.id, inclusive = false)
    } else {
        navigate(tab.route) {
            popUpTo(graph.findStartDestination().id) { saveState = true }
            launchSingleTop = true
            restoreState = true
        }
    }
}
