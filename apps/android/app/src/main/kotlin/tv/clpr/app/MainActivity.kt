package tv.clpr.app

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.core.content.edit
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.createSavedStateHandle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavController
import androidx.navigation.NavDestination.Companion.hasRoute
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.navigation
import androidx.navigation.compose.rememberNavController
import androidx.navigation.toRoute
import kotlinx.serialization.Serializable

class MainActivity : ComponentActivity() {
    /** A link that another app sent here and that isn't open yet. */
    private var link by mutableStateOf<String?>(null)

    /** Text that another app shared here and that isn't open yet. */
    private var shared by mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Android repeats the first intent when it restores the app or reopens it from Recents.
        val isRepeated = savedInstanceState != null || intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (!isRepeated) {
            link = intent.dataString
            shared = intent.sharedText()
        }
        val bars = SystemBarStyle.dark(Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        setContent { ClprApp(session(applicationContext), link, shared, { shared = null }) { link = null } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.sharedText()?.let { shared = it }
        link = intent.dataString ?: return
    }

    private fun Intent.sharedText() = if (action == Intent.ACTION_SEND) getStringExtra(Intent.EXTRA_TEXT) else null

    private companion object {
        private var session: Session? = null

        /** One session for as long as the app runs, whatever happens to its window. */
        fun session(context: Context) =
            session ?: Session(ApiClient.live(context), onSignOut = { forgetDrafts(context) }).also { session = it }

        /** Comments and submissions that weren't sent aren't for the next person to read or send. */
        private fun forgetDrafts(context: Context) = listOf("drafts", "submission").forEach {
            context.getSharedPreferences(it, Context.MODE_PRIVATE).edit { clear() }
        }
    }
}

@Serializable
private data object ClipsTab

@Serializable
private data object BrowseTab

@Serializable
private data object SearchTab

@Serializable
private data object LibraryTab

@Serializable
private data object YouTab

enum class Tab(val route: Any, val label: String, @param:DrawableRes val icon: Int) {
    Clips(ClipsTab, "Clips", R.drawable.ic_clips),
    Browse(BrowseTab, "Browse", R.drawable.ic_browse),
    Library(LibraryTab, "Library", R.drawable.ic_library),
    Search(SearchTab, "Search", R.drawable.ic_search),
    You(YouTab, "You", R.drawable.ic_you),
}

@Serializable
private data object Feed

@Serializable
private data object Browse

@Serializable
private data class SectionRoute(val section: BrowseSection)

@Serializable
data object Help

@Serializable
private data object Search

@Serializable
private data object Library

@Serializable
private data object You

/**
 * Opens [link], or a submission of the text another app [shared], over whatever is on
 * screen, then calls [onLinkOpened] or [onSharedOpened].
 */
@Composable
fun ClprApp(
    session: Session,
    link: String? = null,
    shared: String? = null,
    onSharedOpened: () -> Unit = {},
    onLinkOpened: () -> Unit = {},
) = Theme {
    val signIn = viewModel { SignInModel(session, createSavedStateHandle()) }
    LaunchedEffect(link) {
        if (link == null || !TwitchSignIn.isCallback(link)) return@LaunchedEffect
        signIn.finish(link)
        onLinkOpened()
    }
    // Asked when the app comes forward and after signing in, not on a timer.
    LifecycleResumeEffect(session, session.account?.id) {
        session.refreshUnread()
        onPauseOrDispose {}
    }
    CompositionLocalProvider(LocalSession provides session) {
        key(session.generation) {
            Tabs(session, link?.takeUnless(TwitchSignIn::isCallback), onLinkOpened, shared, onSharedOpened)
        }
        session.prompt?.let { SignInDialog(signIn, it.purpose) }
        if (session.offersInterests) InterestsDialog(session)
    }
}

@Composable
private fun Tabs(
    session: Session, link: String?, onLinkOpened: () -> Unit, shared: String?, onSharedOpened: () -> Unit,
) {
    val api = session.api
    val nav = rememberNavController()
    val destination = nav.currentBackStackEntryAsState().value?.destination
    val showsTabs = destination != null &&
        listOf(ClipRoute::class, CommentsRoute::class, PlaybackRoute::class, SubmitRoute::class)
            .none { destination.hasRoute(it) }
    val screens = remember(nav) { Navigator(nav, api) }
    val context = LocalContext.current

    Column {
        // The tab bar covers the system's navigation area when it is there.
        val insets = if (showsTabs) Modifier.consumeWindowInsets(WindowInsets.navigationBars) else Modifier
        Box(Modifier.weight(1f).then(insets)) {
            NavHost(nav, startDestination = ClipsTab, modifier = Modifier.fillMaxSize()) {
                navigation<ClipsTab>(startDestination = Feed) {
                    composable<Feed> {
                        val preferences = LocalContext.current.getSharedPreferences("feed", Context.MODE_PRIVATE)
                        val model = viewModel { FeedModel(api, FeedChoice.saved(preferences)) { it.save(preferences) } }
                        FeedScreen(model, screens::openClip, screens::open)
                    }
                    sharedScreens(screens)
                }
                navigation<BrowseTab>(startDestination = Browse) {
                    composable<Browse> { BrowseScreen { screens.open(SectionRoute(it)) } }
                    composable<SectionRoute> { entry ->
                        SectionScreen(entry.toRoute<SectionRoute>().section, api, screens::back, screens::open) {
                            screens.open(CountdownRoute(it.editionDate, it.seriesSlug, it.title))
                        }
                    }
                    sharedScreens(screens)
                }
                navigation<LibraryTab>(startDestination = Library) {
                    composable<Library> { LibraryScreen(screens::open) }
                    sharedScreens(screens)
                }
                navigation<SearchTab>(startDestination = Search) {
                    composable<Search> {
                        val preferences = LocalContext.current.getSharedPreferences("search", Context.MODE_PRIVATE)
                        val model = viewModel { SearchModel(api, preferences.savedSearches(), preferences::saveSearches) }
                        SearchScreen(model, screens::open, screens::openClip)
                    }
                    sharedScreens(screens)
                }
                navigation<YouTab>(startDestination = You) {
                    composable<You> { YouScreen(screens::open) }
                    composable<Help> { HelpScreen(screens::back) }
                    sharedScreens(screens)
                }
            }
            // Without the tab bar, stay clear of the system's buttons, the keyboard and a text box at the bottom.
            val lift = if (showsTabs) Modifier else Modifier.navigationBarsPadding().imePadding().padding(bottom = 64.dp)
            NoticeBar(session, Modifier.align(Alignment.BottomCenter).then(lift))
        }
        LaunchedEffect(session.clipToAdd) {
            val clip = session.clipToAdd ?: return@LaunchedEffect
            session.clipToAdd = null
            screens.open(AddToPlaylistRoute(clip.id))
        }
        fun open(route: Any) = when {
            route is Tab -> nav.switchTo(route)
            // Its first screen says why to sign in.
            route is LibraryRoute && !session.isSignedIn -> nav.switchTo(Tab.Library)
            !nav.isShowing(route) -> nav.navigate(route)
            else -> Unit
        }
        LaunchedEffect(link) {
            val route = routeFor(link ?: return@LaunchedEffect)
            if (route == null) context.openInBrowser(link) else open(route)
            onLinkOpened()
        }
        LaunchedEffect(shared) {
            val route = routeFor(SubmitModel.address(shared ?: return@LaunchedEffect)) ?: SubmitRoute(shared)
            val isOpen = route is SubmitRoute && nav.isShowing(route)
            if (isOpen) nav.currentBackStackEntry?.savedStateHandle?.set(SHARED_LATER, shared) else open(route)
            onSharedOpened()
        }
        if (showsTabs) {
            NavigationBar(containerColor = Theme.surface) {
                Tab.entries.forEach { tab ->
                    val unread = if (tab == Tab.You) session.unread else 0
                    NavigationBarItem(
                        // The item's picture isn't read out, so the number is said here.
                        modifier = Modifier.semantics {
                            if (unread > 0) stateDescription = "$unread unread notifications"
                        },
                        selected = destination.hierarchy.any { it.hasRoute(tab.route::class) },
                        onClick = { nav.switchTo(tab) },
                        icon = { TabIcon(tab, unread) },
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

/** A tab's picture, with the number of unread notifications on it. */
@Composable
private fun TabIcon(tab: Tab, unread: Int) {
    BadgedBox(
        badge = {
            if (unread > 0) {
                Badge(containerColor = Theme.warning, contentColor = Theme.background) {
                    Text("$unread")
                }
            }
        },
    ) { Icon(painterResource(tab.icon), contentDescription = null) }
}

/** Whether [route], as made by [routeFor], is already on screen. */
fun NavController.isShowing(route: Any): Boolean {
    val current = currentBackStackEntry ?: return false
    return when (route) {
        is ClipRoute -> current.shows<ClipRoute> { it == route }
        is UserRoute -> current.shows<UserRoute> { it == route }
        // A link doesn't know the title.
        is PlaylistRoute -> current.shows<PlaylistRoute> { it.id == route.id }
        is ClipCollection -> current.shows<ClipCollection> { it.kind == route.kind && it.id == route.id }
        is TagRoute -> current.shows<TagRoute> { it.slug == route.slug }
        is CollectionRoute -> current.shows<CollectionRoute> { it.id == route.id }
        is LibraryRoute -> current.shows<LibraryRoute> { it == route }
        // Never on top of what is being typed.
        is SubmitRoute -> current.destination.hasRoute<SubmitRoute>()
        is CountdownRoute -> current.shows<CountdownRoute> { it.day == route.day && it.series == route.series }
        else -> false
    }
}

private inline fun <reified T : Any> NavBackStackEntry.shows(matches: (T) -> Boolean) =
    destination.hasRoute<T>() && matches(toRoute<T>())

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
