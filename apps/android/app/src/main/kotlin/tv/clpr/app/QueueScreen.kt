package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Composable
fun QueueScreen(nav: Navigator) {
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { LoadedModel { api.queue() } }
    ReloadAfterChanges(LibraryPart.Queue) { model.reload(isQuiet = true) }
    var isEditing by rememberSaveable { mutableStateOf(false) }
    var asksToClear by rememberSaveable { mutableStateOf(false) }
    var asksForTitle by rememberSaveable { mutableStateOf(false) }
    val items = model.value.orEmpty()

    Screen(LibraryPart.Queue.title, nav::back, actions = {
        when {
            items.isEmpty() -> {}
            isEditing -> TextButton({ isEditing = false }) { Text("Done", color = Theme.link, style = Theme.title) }
            else -> OverflowMenu("More") { close ->
                MenuItem("Reorder and remove clips") { close(); isEditing = true }
                MenuItem("Save as a playlist") { close(); asksForTitle = true }
                MenuItem("Empty queue") { close(); asksToClear = true }
            }
        }
    }) { modifier ->
        Loaded(model, "clips", modifier) {
            if (it.isEmpty()) {
                Message("Your queue is empty", "Hold a clip in any list, then tap Add to queue.")
            } else {
                QueueList(it, model, isEditing, nav)
            }
        }
    }
    if (asksToClear) {
        ConfirmDialog("Empty your queue?", null, "Empty queue", { asksToClear = false }) {
            session.perform("change your queue", "Couldn't empty your queue.") {
                api.text(Method.DELETE, "queue")
                session.changed(LibraryPart.Queue)
            }
        }
    }
    if (asksForTitle) {
        SaveQueueDialog({ asksForTitle = false }) { title, empties ->
            session.perform("make playlists", "Couldn't make the playlist.") {
                api.saveQueue(title, empties)
                session.changed(LibraryPart.Playlists)
                if (empties) session.changed(LibraryPart.Queue)
                session.show("Saved as $title. Find it under Playlists.")
            }
        }
    }
}

@Composable
private fun QueueList(items: List<QueueItem>, model: LoadedModel<List<QueueItem>>, isEditing: Boolean, nav: Navigator) {
    val session = LocalSession.current
    val api = session.api
    val state = rememberLazyListState()

    /** Sends a change that the list already shows. If it fails, the queue loads again. */
    fun send(failure: String, request: suspend () -> Unit) = session.perform("change your queue", failure) {
        try {
            request()
        } catch (error: ApiError) {
            model.reload(isQuiet = true)
            throw error
        }
    }

    fun move(id: String, to: (from: Int) -> Int) {
        model.value = model.value?.let { list -> list.indexOfFirst { it.id == id }.let { list.moved(it, to(it)) } }
    }

    fun savePlace(id: String) {
        val index = model.value.orEmpty().indexOfFirst { it.id == id }
        if (index >= 0) send("Couldn't move the clip.") { api.moveQueueItem(id, index + 1) }
    }

    val dragging = rememberRowDragging(
        state,
        onMove = { id, to -> move(id) { model.value.orEmpty().indexOfFirst { it.id == to } } },
        onDrop = ::savePlace,
    )

    fun play(start: Int) = nav.play(PlaybackRoute("Queue", null, start), items.map { PlaybackEntry(it.clip, it.id) })

    LazyColumn(Modifier.fillMaxSize(), state) {
        if (!isEditing) item { PrimaryButton("Play all", Modifier.padding(16.dp)) { play(0) } }
        itemsIndexed(items, key = { _, item -> item.id }, contentType = { _, _ -> MOVABLE }) { index, item ->
            val clip = item.clip
            if (isEditing) {
                EditableRow(
                    item.id, clip.title, clip.byline, dragging,
                    onStep = { step -> move(item.id) { it + step }; savePlace(item.id) },
                    onRemove = {
                        model.value = model.value?.filter { it.id != item.id }
                        send("Couldn't remove the clip.") { api.text(Method.DELETE, "queue/${item.id}") }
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
private fun SaveQueueDialog(onDismiss: () -> Unit, onSave: (title: String, empties: Boolean) -> Unit) {
    var title by rememberSaveable { mutableStateOf("") }
    var empties by rememberSaveable { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton({ onDismiss(); onSave(title.trim(), empties) }, enabled = title.isNotBlank()) {
                Text("Save", color = if (title.isNotBlank()) Theme.link else Theme.textSecondary, style = Theme.title)
            }
        },
        dismissButton = { TextButton(onDismiss) { Text("Cancel", color = Theme.link, style = Theme.title) } },
        title = { Text("Save queue as a playlist", style = Theme.title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("The playlist starts out private.", style = Theme.body)
                FormField("Title", title, { title = it }, limit = 100)
                Row(
                    Modifier.fillMaxWidth().toggleable(empties, role = Role.Checkbox) { empties = it }.heightIn(min = 48.dp),
                    Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
                ) {
                    Checkbox(empties, onCheckedChange = null)
                    Text("Empty the queue too", color = Theme.textPrimary, style = Theme.body)
                }
            }
        },
        shape = RectangleShape,
        containerColor = Theme.surface,
    )
}

class QueueItem(val id: String, val clip: Clip)

@Serializable
private class QueueContents(val items: List<Item>?) {
    @Serializable
    class Item(val id: String, val clip: Clip?)
}

/** Everything not played yet. A queue holds at most 500 clips. */
suspend fun ApiClient.queue(): List<QueueItem> =
    get<Envelope<QueueContents>>("queue", "limit" to "500").data.items.orEmpty()
        .mapNotNull { item -> item.clip?.let { QueueItem(item.id, it) } }

/** Positions start at 1. */
suspend fun ApiClient.moveQueueItem(id: String, position: Int) {
    text(
        Method.PATCH, "queue/reorder",
        buildJsonObject {
            put("item_id", id)
            put("new_position", position)
        },
    )
}

suspend fun ApiClient.markPlayed(queueItem: String) {
    text(Method.POST, "queue/$queueItem/played")
}

suspend fun ApiClient.saveQueue(title: String, empties: Boolean) {
    text(
        Method.POST, "queue/convert-to-playlist",
        buildJsonObject {
            put("title", title)
            put("clear_queue", empties)
            put("only_unplayed", true)
        },
    )
}
