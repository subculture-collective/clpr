package tv.clpr.app

import androidx.annotation.DrawableRes
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.NumberFormat
import kotlin.math.roundToInt
import kotlin.time.Duration.Companion.hours
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.serialization.Serializable

/** The screen replaces [title] with the playlist's own once it loads. */
@Serializable
data class PlaylistRoute(val id: String, val title: String)

private enum class PlaylistDialog { Edit, Copy, Delete }

@Composable
fun PlaylistScreen(route: PlaylistRoute, nav: Navigator) {
    val id = route.id
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { LoadedModel { api.playlist(id) } }
    ReloadAfterChanges(LibraryPart.Playlists) { model.reload(isQuiet = true) }
    var isEditing by rememberSaveable { mutableStateOf(false) }
    var dialog by rememberSaveable { mutableStateOf<PlaylistDialog?>(null) }
    var privateLink by rememberSaveable { mutableStateOf<String?>(null) }
    val playlist = model.value
    val isOwner = playlist != null && playlist.userId == session.account?.id

    Screen(playlist?.title ?: route.title, nav::back, actions = {
        when {
            playlist == null -> {}
            isEditing -> TextButton({ isEditing = false }) { Text("Done", color = Theme.link, style = Theme.title) }
            else -> PlaylistMenu(
                playlist, isOwner, onEdit = { isEditing = true }, onDialog = { dialog = it },
                onPeople = { nav.open(PeopleRoute(id, isOwner || playlist.currentUserPermission == Permission.Admin)) },
                onPrivateLink = {
                    session.perform("share playlists", "Couldn't make a link.") { privateLink = api.shareLink(id) }
                },
            )
        }
    }) { modifier ->
        Loaded(model, "playlists", modifier) { PlaylistClips(it, model, isEditing, nav) }
    }

    if (playlist != null) {
        when (dialog) {
            PlaylistDialog.Edit -> PlaylistForm("Edit playlist", "Save", playlist.draft, isOwner, { dialog = null }) {
                api.updatePlaylist(id, it, setsVisibility = isOwner)
                session.changed(LibraryPart.Playlists)
            }
            PlaylistDialog.Copy -> PlaylistForm(
                "Copy playlist", "Copy",
                playlist.draft.copy(title = "Copy of ${playlist.title}".take(100), visibility = PlaylistVisibility.Private),
                onDismiss = { dialog = null },
            ) {
                val copy = api.copyPlaylist(id, it)
                session.changed(LibraryPart.Playlists)
                nav.open(PlaylistRoute(copy.id, copy.title))
            }
            PlaylistDialog.Delete -> ConfirmDialog(
                "Delete ${playlist.title}?", "Its clips stay on clpr. You can't undo this.", "Delete playlist", { dialog = null },
            ) {
                val leave = nav.closer()
                session.perform("delete playlists", "Couldn't delete the playlist.") {
                    api.text(Method.DELETE, "playlists/$id")
                    leave()
                    session.changed(LibraryPart.Playlists)
                    session.show("Playlist deleted.")
                }
            }
            null -> {}
        }
    }
    privateLink?.let { link ->
        val context = LocalContext.current
        ConfirmDialog(
            "Private link", "Anyone with this link can see the playlist, even though it's private.", "Share link",
            { privateLink = null }, isHarmful = false,
        ) { context.share(link) }
    }
}

@Composable
private fun PlaylistMenu(
    playlist: PlaylistDetail,
    isOwner: Boolean,
    onEdit: () -> Unit,
    onDialog: (PlaylistDialog) -> Unit,
    onPeople: () -> Unit,
    onPrivateLink: () -> Unit,
) {
    val session = LocalSession.current
    OverflowMenu("More") { close ->
        if (playlist.canEdit(isOwner)) {
            MenuItem("Edit details") { close(); onDialog(PlaylistDialog.Edit) }
            if (!playlist.clips.isNullOrEmpty()) MenuItem("Reorder and remove clips") { close(); onEdit() }
            if (playlist.visibility == PlaylistVisibility.Private) MenuItem("Share a private link") { close(); onPrivateLink() }
        }
        if (isOwner || playlist.currentUserPermission != null) MenuItem("People") { close(); onPeople() }
        MenuItem("Make a copy") {
            close()
            session.perform("copy playlists", "") { onDialog(PlaylistDialog.Copy) }
        }
        if (isOwner) MenuItem("Delete playlist") { close(); onDialog(PlaylistDialog.Delete) }
    }
}

private fun PlaylistDetail.canEdit(isOwner: Boolean) =
    isOwner || currentUserPermission == Permission.Edit || currentUserPermission == Permission.Admin

@Composable
private fun PlaylistClips(playlist: PlaylistDetail, model: LoadedModel<PlaylistDetail>, isEditing: Boolean, nav: Navigator) {
    val session = LocalSession.current
    val api = session.api
    val clips = playlist.clips.orEmpty()
    val state = rememberLazyListState()

    /** Sends a change that the list already shows. If it fails, the playlist loads again. */
    fun send(failure: String, request: suspend () -> Unit) = session.perform("change playlists", failure) {
        try {
            request()
        } catch (error: ApiError) {
            model.reload(isQuiet = true)
            throw error
        }
    }

    fun show(change: (List<Clip>) -> List<Clip>) {
        model.value = model.value?.let { it.copy(clips = change(it.clips.orEmpty())) }
    }

    fun saveOrder() {
        val ids = model.value?.clips.orEmpty().map(Clip::id)
        send("Couldn't move the clip.") { api.reorderClips(ids, playlist.id) }
    }

    val dragging = rememberRowDragging(
        state,
        onMove = { id, to -> show { list -> list.moved(list.indexOfFirst { it.id == id }, list.indexOfFirst { it.id == to }) } },
        onDrop = { saveOrder() },
    )

    // Not after each removal: loading again would undo one that is still on its way.
    var hasRemoved by remember { mutableStateOf(false) }
    DisposableEffect(Unit) { onDispose { if (hasRemoved) session.changed(LibraryPart.Playlists) } }

    fun play(start: Int) = nav.play(PlaybackRoute(playlist.title, playlist.id, start), clips.map { PlaybackEntry(it) })

    LazyColumn(Modifier.fillMaxSize(), state) {
        if (!isEditing) item { PlaylistHeader(playlist, model) { play(0) } }
        itemsIndexed(clips, key = { _, clip -> clip.id }, contentType = { _, _ -> MOVABLE }) { index, clip ->
            if (isEditing) {
                EditableRow(
                    clip.id, clip.title, clip.byline, dragging,
                    onStep = { show { list -> list.moved(index, index + it) }; saveOrder() },
                    onRemove = {
                        show { list -> list.filter { it.id != clip.id } }
                        hasRemoved = true
                        send("Couldn't remove the clip.") { api.text(Method.DELETE, "playlists/${playlist.id}/clips/${clip.id}") }
                    },
                )
            } else {
                LinkRow(clip.title, clip.byline, image = clip.picture, menu = { ClipMenu(clip, it) }) { play(index) }
            }
            HorizontalDivider(color = Theme.border)
        }
    }
}

@Composable
private fun PlaylistHeader(playlist: PlaylistDetail, model: LoadedModel<PlaylistDetail>, onPlay: () -> Unit) {
    val session = LocalSession.current
    val api = session.api
    val context = LocalContext.current
    val isOwner = playlist.userId == session.account?.id
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
        playlist.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Badge(playlist.visibility.title)
            if (playlist.scriptId != null) Badge("Auto-updated")
        }
        Text(facts(playlist), color = Theme.textTertiary, style = Theme.data)
        Row(Modifier.intoMargins().fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            IconToggle(
                playlist.isLiked, "Like playlist" to "Unlike playlist", R.drawable.ic_like to R.drawable.ic_like_filled,
                "like playlists", Modifier.semantics { stateDescription = count(playlist.likeCount, "like") },
                { isLiked -> model.value = model.value?.let { it.copy(isLiked = isLiked, likeCount = it.likeCount + if (isLiked) 1 else -1) } },
            ) { api.like(playlist.id, it) }
            Text(
                NumberFormat.getInstance().format(playlist.likeCount), Modifier.clearAndSetSemantics {}, Theme.textSecondary,
                style = Theme.data,
            )
            Spacer(Modifier.weight(1f))
            IconToggle(
                playlist.isBookmarked, "Save playlist" to "Remove from saved playlists",
                R.drawable.ic_bookmark to R.drawable.ic_bookmark_filled, "save playlists",
                Modifier.semantics { playlist.bookmarkCount?.let { stateDescription = count(it, "save") } },
                { isSaved ->
                    model.value = model.value?.let {
                        it.copy(isBookmarked = isSaved, bookmarkCount = it.bookmarkCount?.plus(if (isSaved) 1 else -1))
                    }
                },
            ) {
                api.bookmark(playlist.id, it)
                session.changed(LibraryPart.Playlists)
                session.show(if (it) "Saved to your library." else "Removed from your saved playlists.")
            }
            playlist.bookmarkCount?.let {
                Text(
                    NumberFormat.getInstance().format(it), Modifier.clearAndSetSemantics {}, Theme.textSecondary,
                    style = Theme.data,
                )
            }
            if (playlist.visibility != PlaylistVisibility.Private) {
                ActionButton("Share playlist", R.drawable.ic_share) { context.share(Website.playlist(playlist.id)) }
            }
        }
        if (playlist.clips.isNullOrEmpty()) {
            Text(
                if (playlist.canEdit(isOwner)) "No clips yet. Tap Watch later on a clip to add it here." else "No clips yet.",
                color = Theme.textSecondary, style = Theme.body,
            )
        } else {
            PrimaryButton("Play all", onClick = onPlay)
        }
    }
}

/** A picture that is on or off. [set] shows the change at once, and puts it back if [request] fails. */
@Composable
private fun IconToggle(
    isOn: Boolean,
    titles: Pair<String, String>,
    @DrawableRes icons: Pair<Int, Int>,
    purpose: String,
    modifier: Modifier,
    set: (Boolean) -> Unit,
    request: suspend (Boolean) -> Unit,
) {
    val session = LocalSession.current
    val title = if (isOn) titles.second else titles.first
    ActionButton(title, if (isOn) icons.second else icons.first, modifier) {
        session.perform(purpose, "Couldn't ${title.replaceFirstChar(Char::lowercase)}.") {
            set(!isOn)
            try {
                request(!isOn)
            } catch (error: ApiError) {
                set(isOn)
                throw error
            }
        }
    }
}

@Composable
private fun Badge(text: String) = Text(
    text, Modifier.border(1.dp, Theme.border).padding(horizontal = 8.dp, vertical = 4.dp), Theme.textSecondary,
    style = Theme.data,
)

private fun facts(playlist: PlaylistDetail): String {
    val clips = playlist.clips.orEmpty()
    val length = clips.sumOf { it.length ?: 0.0 }.roundToInt().seconds
    return listOfNotNull(
        count(clips.size, "clip"),
        // "1h 5m" or "4m 30s"
        (if (length >= 1.hours) length.inWholeMinutes.minutes else length).toString().takeIf { length >= 1.seconds },
        playlist.creator?.let { "by ${it.displayName}" },
        playlist.createdAt?.let { "created ${it.ago}" },
    ).joinToString(" · ")
}
