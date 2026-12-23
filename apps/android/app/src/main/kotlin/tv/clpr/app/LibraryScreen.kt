package tv.clpr.app

import android.text.format.DateUtils
import androidx.annotation.Keep
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlin.time.Clock
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/** The parts of the library, whose screens load again after a change. */
@Keep
enum class LibraryPart(val title: String, val detail: String) {
    Saved("Saved clips", "Every clip you save."),
    Playlists("Playlists", "Yours, and the ones you save."),
    SmartPlaylists("Smart playlists", "New ones made for you, by your rules."),
    Queue("Queue", "What to watch next."),
    History("Watch history", "What you've played."),
}

@Serializable
data class LibraryRoute(val part: LibraryPart)

fun NavGraphBuilder.libraryScreens(nav: Navigator) {
    composable<LibraryRoute> { entry ->
        when (entry.toRoute<LibraryRoute>().part) {
            LibraryPart.Saved -> SavedClipsScreen(nav)
            LibraryPart.Playlists -> PlaylistsScreen(nav)
            LibraryPart.SmartPlaylists -> SmartPlaylistsScreen(nav)
            LibraryPart.Queue -> QueueScreen(nav)
            LibraryPart.History -> HistoryScreen(nav)
        }
    }
    composable<PlaylistRoute> { PlaylistScreen(it.toRoute(), nav) }
    composable<SmartPlaylistRoute> { SmartPlaylistScreen(it.toRoute<SmartPlaylistRoute>().id, nav) }
    composable<PeopleRoute> {
        val route = it.toRoute<PeopleRoute>()
        PeopleScreen(route.playlistId, route.canManage, nav::back)
    }
    composable<AddToPlaylistRoute> { AddToPlaylistScreen(it.toRoute<AddToPlaylistRoute>().clipId, nav) }
    composable<PlaybackRoute> { entry -> PlaybackScreen(entry.toRoute(), nav::lineup, nav) }
}

@Composable
fun LibraryScreen(onOpen: (LibraryRoute) -> Unit) = Screen("Library") { modifier ->
    val session = LocalSession.current
    if (!session.isSignedIn) {
        Column(modifier) {
            Message(
                "Your clips, kept",
                "Sign in to save clips, build playlists, line up a queue, and find what you watched.",
            ) { PrimaryButton("Sign in with Twitch") { session.prompt = Session.Prompt() } }
        }
        return@Screen
    }
    Column(modifier.verticalScroll(rememberScrollState())) {
        LibraryPart.entries.forEach {
            LinkRow(it.title, it.detail) { onOpen(LibraryRoute(it)) }
            HorizontalDivider(color = Theme.border)
        }
    }
}

enum class SavedOrder(val title: String) {
    Newest("Recently saved"), Top("Most points"), Discussed("Most comments")
}

@Composable
fun SavedClipsScreen(nav: Navigator) {
    val model = viewModel {
        ChoiceListModel(SavedOrder.Newest, Clip::id) { order, page: Int? -> nav.api.savedClips(order, page ?: 1) }
    }
    ReloadAfterChanges(LibraryPart.Saved, model.list::reload)
    Screen(LibraryPart.Saved.title, nav::back, actions = {
        MenuButton("Sort", R.drawable.ic_sort) { close ->
            SavedOrder.entries.forEach {
                MenuItem(it.title, Modifier.semantics { selected = it == model.choice }) { close(); model.choose(it) }
            }
        }
    }) { modifier ->
        ClipList(
            model.list, ListCopy("clips", "No saved clips", "Tap the bookmark under a clip to keep it here."), modifier,
            nav::openClip,
        )
    }
}

enum class HistoryFilter(val title: String, val value: String) {
    All("All", "all"), Unfinished("Unfinished", "in-progress"), Finished("Finished", "completed")
}

@Composable
fun HistoryScreen(nav: Navigator) {
    val session = LocalSession.current
    var asksToClear by remember { mutableStateOf(false) }
    val model = viewModel {
        ChoiceListModel(HistoryFilter.All, WatchedClip::id) { filter, start: Int? -> nav.api.history(filter, start ?: 0) }
    }
    ReloadAfterChanges(LibraryPart.History, model.list::reload)
    Screen(LibraryPart.History.title, nav::back, actions = {
        ActionButton("Clear history", R.drawable.ic_delete) { asksToClear = true }
    }) { modifier ->
        Column(modifier) {
            SegmentPicker(HistoryFilter.entries, model.choice, HistoryFilter::title, model::choose)
            PagedList(
                model.list, ListCopy("clips", "Nothing here yet", "Clips you play show up here."), heading = WatchedClip::day,
            ) { _, entry ->
                val clip = entry.clip ?: return@PagedList
                LinkRow(
                    clip.title, entry.detail, image = clip.picture, menu = { ClipMenu(clip, it) },
                    watched = if (entry.completed) 100.0 else entry.progressPercent,
                    prompt = "Resume".takeUnless { entry.completed },
                ) { nav.openClip(clip) }
            }
        }
    }
    if (asksToClear) {
        ConfirmDialog(
            "Clear your watch history?", "This removes every clip from it, here and on clpr.tv.", "Clear history",
            { asksToClear = false },
        ) {
            session.perform("clear your history", "Couldn't clear your history.") {
                session.api.text(Method.DELETE, "watch-history")
                session.changed(LibraryPart.History)
            }
        }
    }
}

@Serializable
class WatchedClip(
    val id: String, val clip: Clip?, val progressPercent: Double, val completed: Boolean, val watchedAt: Instant,
    val progressSeconds: Int = 0, val durationSeconds: Int = 0,
) {
    val progress: String
        get() {
            if (completed) return "Finished"
            val percent = "${progressPercent.toInt()} percent watched"
            if (durationSeconds <= 0) return percent
            fun clock(seconds: Int) = "%d:%02d".format(seconds / 60, seconds % 60)
            return "${clock(progressSeconds)} of ${clock(durationSeconds)} · $percent"
        }

    /** Who and what it showed, how far the person got and when. */
    val detail: String
        get() = listOf(
            listOfNotNull(clip?.broadcasterName, clip?.gameName).joinToString(" · "),
            progress,
            "Watched " + DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withZone(ZoneId.systemDefault())
                .format(java.time.Instant.ofEpochMilli(watchedAt.toEpochMilliseconds())),
        ).joinToString("\n")

    /** "Today", "Yesterday" or a date. */
    val day: String
        get() = DateUtils.getRelativeTimeSpanString(
            watchedAt.toEpochMilliseconds(), Clock.System.now().toEpochMilliseconds(), DateUtils.DAY_IN_MILLIS,
        ).toString()
}

@Serializable
private class History(val history: List<WatchedClip>?, val hasMore: Boolean = false)

suspend fun ApiClient.savedClips(order: SavedOrder, page: Int): Page<Clip, Int> = get<ListEnvelope<Clip>>(
    "favorites", "sort" to order.name.lowercase(), "page" to "$page", "limit" to "25",
).page(page)

suspend fun ApiClient.history(filter: HistoryFilter, start: Int): Page<WatchedClip, Int> {
    val found = get<History>("watch-history", "filter" to filter.value, "limit" to "50", "offset" to "$start")
    return Page(found.history.orEmpty().filter { it.clip != null }, if (found.hasMore) start + 50 else null)
}
