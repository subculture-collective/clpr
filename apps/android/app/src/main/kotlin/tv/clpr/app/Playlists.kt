package tv.clpr.app

import androidx.annotation.Keep
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Instant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
enum class PlaylistVisibility(val title: String, val explanation: String) {
    @SerialName("private")
    Private("Private", "Only you and the people you add can see it."),

    @SerialName("unlisted")
    Unlisted("Unlisted", "Anyone with the link can see it."),

    @SerialName("public")
    Public("Public", "Anyone can find it on clpr."),
}

@Serializable
enum class Permission(val title: String) {
    @SerialName("view")
    View("Can view"),

    @SerialName("edit")
    Edit("Can edit"),

    @SerialName("admin")
    Admin("Can edit and add people"),
}

@Serializable
data class Person(
    val id: String, val username: String, val displayName: String, val avatarUrl: String?, val bio: String? = null,
)

@Serializable
data class PlaylistDetail(
    val id: String,
    val userId: String,
    val title: String,
    val description: String?,
    val coverUrl: String?,
    val visibility: PlaylistVisibility,
    val likeCount: Int,
    val isLiked: Boolean,
    val isBookmarked: Boolean,
    val bookmarkCount: Int? = null,
    val createdAt: Instant? = null,
    /** Set when a script keeps the playlist up to date. */
    val scriptId: String? = null,
    /** Set for people the owner added. */
    val currentUserPermission: Permission?,
    val creator: Person?,
    val clips: List<Clip>?,
) {
    val draft get() = PlaylistDraft(title, description.orEmpty(), coverUrl.orEmpty(), visibility)
}

/** What someone fills in about a playlist. */
data class PlaylistDraft(
    val title: String = "",
    val description: String = "",
    val coverUrl: String = "",
    val visibility: PlaylistVisibility = PlaylistVisibility.Private,
)

@Keep
enum class PlaylistOwner(val title: String, val path: String, val copy: ListCopy) {
    You("Yours", "playlists", ListCopy("playlists", "No playlists yet", "Tap the plus button to make one.")),
    Others(
        "Saved", "playlists/bookmarks",
        ListCopy("playlists", "No saved playlists", "Tap the bookmark on a playlist to keep it here."),
    ),
}

@Composable
fun PlaylistsScreen(nav: Navigator) {
    val session = LocalSession.current
    var isCreating by rememberSaveable { mutableStateOf(false) }
    val model = viewModel {
        ChoiceListModel(PlaylistOwner.You, Playlist::id) { owner, page: Int? -> nav.api.playlists(owner, page ?: 1) }
    }
    ReloadAfterChanges(LibraryPart.Playlists, model.list::reload)
    Screen(LibraryPart.Playlists.title, nav::back, actions = {
        ActionButton("New playlist", R.drawable.ic_add) { isCreating = true }
    }) { modifier ->
        Column(modifier) {
            SegmentPicker(PlaylistOwner.entries, model.choice, PlaylistOwner::title, model::choose)
            PagedList(model.list, model.choice.copy) { _, playlist ->
                val fact = if (model.choice == PlaylistOwner.You) playlist.visibility?.title else playlist.description?.ifBlank { null }
                LinkRow(
                    playlist.title, (playlist.counts + listOfNotNull(fact)).joinToString(" · "),
                    image = RowImage(playlist.image),
                ) { nav.open(playlist.route) }
            }
        }
    }
    if (isCreating) {
        PlaylistForm("New playlist", "Create", PlaylistDraft(), onDismiss = { isCreating = false }) { draft ->
            val playlist = nav.api.createPlaylist(draft)
            session.changed(LibraryPart.Playlists)
            model.choose(PlaylistOwner.You)
            nav.open(PlaylistRoute(playlist.id, playlist.title))
        }
    }
}

/**
 * Creates, edits or copies a playlist, over the whole screen. It closes once [onSave] worked.
 * People who were added to a playlist can't change who sees it, so they don't get to [choose][choosesVisibility].
 */
@Composable
fun PlaylistForm(
    heading: String,
    action: String,
    initial: PlaylistDraft,
    choosesVisibility: Boolean = true,
    onDismiss: () -> Unit,
    onSave: suspend (PlaylistDraft) -> Unit,
) {
    var title by rememberSaveable { mutableStateOf(initial.title) }
    var description by rememberSaveable { mutableStateOf(initial.description) }
    var cover by rememberSaveable { mutableStateOf(initial.coverUrl) }
    var visibility by rememberSaveable { mutableStateOf(initial.visibility) }

    FormDialog(
        heading, action, "Couldn't save the playlist.", isComplete = title.isNotBlank(), onDismiss,
        onSave = { onSave(PlaylistDraft(title.trim(), description.trim(), cover.trim(), visibility)) },
        explain = {
            if (it is ApiError.Server && it.status == 400 && cover.isNotBlank()) {
                "Check the link to the cover picture. It should start with https://."
            } else {
                null
            }
        },
    ) {
        FormField("Title", title, { title = it }, limit = 100)
        FormField("Description (optional)", description, { description = it }, limit = 500, isLong = true)
        FormField(
            "Link to a cover picture (optional)", cover, { cover = it }, limit = 255,
            keyboard = KeyboardOptions(keyboardType = KeyboardType.Uri),
        )
        if (choosesVisibility) VisibilityChoice(visibility) { visibility = it }
    }
}

@Composable
fun VisibilityChoice(chosen: PlaylistVisibility, onChoose: (PlaylistVisibility) -> Unit) {
    FormHeading("Who can see it")
    Column(Modifier.selectableGroup()) {
        PlaylistVisibility.entries.forEach {
            Row(
                Modifier.fillMaxWidth().selectable(it == chosen, role = Role.RadioButton) { onChoose(it) }
                    .heightIn(min = 48.dp).padding(vertical = 8.dp),
                Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
            ) {
                RadioButton(it == chosen, onClick = null)
                Column {
                    Text(it.title, color = Theme.textPrimary, style = Theme.body)
                    Text(it.explanation, color = Theme.textSecondary, style = Theme.body)
                }
            }
        }
    }
}

@Serializable
data class AddToPlaylistRoute(val clipId: String)

/** Choosing a playlist for a clip. */
@Composable
fun AddToPlaylistScreen(clipId: String, nav: Navigator) {
    val session = LocalSession.current
    var isCreating by rememberSaveable { mutableStateOf(false) }

    fun add(playlistId: String, title: String) {
        nav.back()
        session.perform("add clips to a playlist", "Couldn't add the clip to $title.") {
            session.api.addClips(listOf(clipId), playlistId)
            session.changed(LibraryPart.Playlists)
            session.show("Added to $title.")
        }
    }

    Screen("Add to playlist", nav::back, actions = {
        ActionButton("New playlist", R.drawable.ic_add) { isCreating = true }
    }) { modifier ->
        PagedList(
            viewModel { PagedListModel(Playlist::id) { page: Int? -> nav.api.playlists(PlaylistOwner.You, page ?: 1) } },
            ListCopy("playlists", "No playlists yet", "Tap the plus button to make one for this clip."), modifier,
        ) { _, playlist ->
            LinkRow(playlist.title, count(playlist.clipCount, "clip"), image = RowImage(playlist.image)) {
                add(playlist.id, playlist.title)
            }
        }
    }
    if (isCreating) {
        PlaylistForm("New playlist", "Create", PlaylistDraft(), onDismiss = { isCreating = false }) { draft ->
            val playlist = nav.api.createPlaylist(draft)
            session.changed(LibraryPart.Playlists)
            add(playlist.id, playlist.title)
        }
    }
}

/** The answer after a change, which has fewer fields than a playlist that was asked for. */
@Serializable
class SavedPlaylist(val id: String, val title: String)

@Serializable
private class PlaylistPage(val data: PlaylistDetail, val meta: PageMeta)

/** [setsVisibility] is false for people who may not change it; the API would refuse all of it. */
private fun PlaylistDraft.body(setsVisibility: Boolean = true) = buildJsonObject {
    put("title", title)
    put("description", description)
    // The API can't remove a picture and refuses an empty link.
    if (coverUrl.isNotEmpty()) put("cover_url", coverUrl)
    if (setsVisibility) put("visibility", visibility.name.lowercase())
}

private fun clipIds(ids: List<String>) = buildJsonObject { put("clip_ids", JsonArray(ids.map(::JsonPrimitive))) }

suspend fun ApiClient.playlists(owner: PlaylistOwner, page: Int): Page<Playlist, Int> =
    get<ListEnvelope<Playlist>>(owner.path, "page" to "$page", "limit" to "25").page(page)

/** The playlist with all of its clips, so that it can be played and put in order. */
suspend fun ApiClient.playlist(id: String): PlaylistDetail {
    var page = 1
    var found = get<PlaylistPage>("playlists/$id", "page" to "1", "limit" to "100")
    val clips = found.data.clips.orEmpty().toMutableList()
    while (found.meta.hasNext) {
        page += 1
        found = get("playlists/$id", "page" to "$page", "limit" to "100")
        clips += found.data.clips.orEmpty()
    }
    return found.data.copy(clips = clips)
}

suspend fun ApiClient.createPlaylist(draft: PlaylistDraft): SavedPlaylist =
    send<Envelope<SavedPlaylist>>(Method.POST, "playlists", draft.body()).data

suspend fun ApiClient.updatePlaylist(id: String, draft: PlaylistDraft, setsVisibility: Boolean) {
    text(Method.PATCH, "playlists/$id", draft.body(setsVisibility))
}

suspend fun ApiClient.copyPlaylist(id: String, draft: PlaylistDraft): SavedPlaylist =
    send<Envelope<SavedPlaylist>>(Method.POST, "playlists/$id/copy", draft.body()).data

suspend fun ApiClient.addClips(ids: List<String>, playlistId: String) {
    text(Method.POST, "playlists/$playlistId/clips", clipIds(ids))
}

suspend fun ApiClient.reorderClips(ids: List<String>, playlistId: String) {
    text(Method.PUT, "playlists/$playlistId/clips/order", clipIds(ids))
}

suspend fun ApiClient.like(playlistId: String, isLiked: Boolean) {
    text(if (isLiked) Method.POST else Method.DELETE, "playlists/$playlistId/like")
}

suspend fun ApiClient.bookmark(playlistId: String, isBookmarked: Boolean) {
    text(if (isBookmarked) Method.POST else Method.DELETE, "playlists/$playlistId/bookmark")
}

/** A link that opens the playlist whoever may see it. */
suspend fun ApiClient.shareLink(playlistId: String): String {
    @Serializable
    class Link(val shareUrl: String)
    return get<Envelope<Link>>("playlists/$playlistId/share-link").data.shareUrl
}
