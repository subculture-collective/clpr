package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.add

@Serializable
data class CuratedList(
    val id: String,
    val name: String,
    val description: String?,
    val isFeatured: Boolean,
    /** Shown on clpr. */
    val isActive: Boolean,
    val clipCount: Int?,
) {
    val summary
        get() = listOfNotNull(
            if (isActive) "Active" else "Inactive", "Featured".takeIf { isFeatured }, clipCount?.let { count(it, "clip") },
        ).joinToString(" · ")
}

/** What someone fills in. */
data class CuratedDetails(
    val name: String = "",
    val description: String = "",
    val isFeatured: Boolean = false,
    val isActive: Boolean = true,
) {
    fun body() = buildJsonObject {
        put("name", name)
        put("description", description)
        put("is_featured", isFeatured)
        put("is_active", isActive)
    }
}

const val CURATED_LIMIT = 200

@Serializable
private class CuratedPage(val clips: List<Clip>?, val hasMore: Boolean)

suspend fun ApiClient.curatedLists(): List<CuratedList> =
    get<List<CuratedList>?>("admin/discovery-lists", "limit" to "100").orEmpty()

suspend fun ApiClient.curatedList(id: String): CuratedList = get("admin/discovery-lists/$id")

suspend fun ApiClient.curatedClips(id: String): List<Clip> {
    val clips = mutableListOf<Clip>()
    // The API gives at most 100 at a time.
    for (offset in 0..<CURATED_LIMIT step 100) {
        val found = get<CuratedPage>("admin/discovery-lists/$id/clips", "limit" to "100", "offset" to "$offset")
        clips += found.clips.orEmpty()
        if (!found.hasMore) break
    }
    return clips
}

/** A new collection is always shown on clpr. */
suspend fun ApiClient.createCuratedList(details: CuratedDetails): CuratedList =
    send(Method.POST, "admin/discovery-lists", details.body())

suspend fun ApiClient.updateCuratedList(id: String, details: CuratedDetails) {
    text(Method.PUT, "admin/discovery-lists/$id", details.body())
}

suspend fun ApiClient.addToCurated(id: String, clip: String) {
    text(Method.POST, "admin/discovery-lists/$id/clips", buildJsonObject { put("clip_id", clip) })
}

suspend fun ApiClient.reorderCurated(id: String, order: List<String>) {
    text(
        Method.PUT, "admin/discovery-lists/$id/clips/reorder",
        buildJsonObject { putJsonArray("clip_ids") { order.forEach { add(it) } } },
    )
}

@Composable
fun CollectionsAdminScreen(nav: Navigator) {
    val api = nav.api
    val session = LocalSession.current
    var isCreating by rememberSaveable { mutableStateOf(false) }
    Screen("Curated collections", nav::back, actions = {
        ActionButton("New collection", R.drawable.ic_add) { isCreating = true }
    }) { modifier ->
        val model = viewModel { PagedListModel(CuratedList::id) { _: Int? -> Page(api.curatedLists(), null) } }
        ReloadAfterDecisions(model::reload)
        PagedList(
            model, ListCopy("curated collections", "No curated collections yet", "Tap the plus button to make one."),
            modifier,
        ) { _, list ->
            LinkRow(list.name, list.summary) { nav.open(CollectionAdminRoute(list.id, list.name)) }
        }
    }
    if (isCreating) {
        CuratedForm("New collection", "Create", CuratedDetails(), isNew = true, { isCreating = false }) { details ->
            val made = api.createCuratedList(details)
            session.moderationVersion++
            nav.open(CollectionAdminRoute(made.id, made.name))
        }
    }
}

class CuratedContents(val list: CuratedList, val clips: List<Clip>)

private suspend fun ApiClient.curatedContents(id: String) = coroutineScope {
    val list = async { curatedList(id) }
    val clips = async { curatedClips(id) }
    CuratedContents(list.await(), clips.await())
}

private enum class CuratedDialog { Edit, Add }

@Composable
fun CollectionAdminScreen(route: CollectionAdminRoute, nav: Navigator) {
    val api = nav.api
    val session = LocalSession.current
    val id = route.id
    val model = viewModel { LoadedModel { api.curatedContents(id) } }
    var isEditing by rememberSaveable { mutableStateOf(false) }
    var dialog by rememberSaveable { mutableStateOf<CuratedDialog?>(null) }
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    val found = model.value

    Screen(found?.list?.name ?: route.name, nav::back, actions = {
        when {
            found == null -> {}
            isEditing -> TextButton({ isEditing = false }) { Text("Done", color = Theme.link, style = Theme.title) }
            else -> OverflowMenu("More") { close ->
                MenuItem("Edit details") { close(); dialog = CuratedDialog.Edit }
                if (found.clips.isNotEmpty()) MenuItem("Reorder or remove clips") { close(); isEditing = true }
                MenuItem("Delete collection") {
                    close()
                    val leave = nav.closer()
                    confirmation = Confirmation(
                        "Delete ${found.list.name}?",
                        "The collection goes away for everyone. Its clips stay on clpr. You can't undo this.",
                        "Delete", "Couldn't delete the collection.",
                    ) {
                        api.text(Method.DELETE, "admin/discovery-lists/$id")
                        leave()
                        session.show("Collection deleted.")
                    }
                }
            }
        }
    }) { modifier ->
        Loaded(model, "curated collections", modifier) { contents ->
            CuratedClips(contents, model, isEditing, nav, onAdd = { dialog = CuratedDialog.Add }) { clip ->
                confirmation = Confirmation(
                    "Remove this clip?", "${clip.title} leaves this collection. It stays on clpr.",
                    "Remove", "Couldn't remove the clip.",
                ) {
                    api.text(Method.DELETE, "admin/discovery-lists/$id/clips/${clip.id}")
                    model.reload(isQuiet = true)
                    session.show("Clip removed from the collection.")
                }
            }
        }
    }

    if (found != null) {
        when (dialog) {
            CuratedDialog.Edit -> {
                val list = found.list
                CuratedForm(
                    "Edit details", "Save",
                    CuratedDetails(list.name, list.description.orEmpty(), list.isFeatured, list.isActive),
                    isNew = false, { dialog = null },
                ) { details ->
                    api.updateCuratedList(id, details)
                    model.reload(isQuiet = true)
                    session.moderationVersion++
                }
            }
            CuratedDialog.Add -> ClipPicker("Add clip", api, { dialog = null }) { clip ->
                session.decide("Couldn't add the clip.") {
                    api.addToCurated(id, clip.id)
                    model.reload(isQuiet = true)
                    session.show("Clip added.")
                }
            }
            null -> {}
        }
    }
    Confirm(confirmation) { confirmation = null }
}

@Composable
private fun CuratedClips(
    contents: CuratedContents,
    model: LoadedModel<CuratedContents>,
    isEditing: Boolean,
    nav: Navigator,
    onAdd: () -> Unit,
    onRemove: (Clip) -> Unit,
) {
    val session = LocalSession.current
    val list = contents.list
    val clips = contents.clips
    val state = rememberLazyListState()

    fun show(change: (List<Clip>) -> List<Clip>) {
        model.value = model.value?.let { CuratedContents(it.list, change(it.clips)) }
    }
    fun saveOrder() {
        val order = model.value?.clips.orEmpty().map { it.id }
        session.perform("moderate", "Couldn't move the clip.") {
            try {
                nav.api.reorderCurated(list.id, order)
            } catch (error: ApiError) {
                model.reload(isQuiet = true)
                throw error
            }
        }
    }
    val dragging = rememberRowDragging(
        state,
        onMove = { id, to -> show { all -> all.moved(all.indexOfFirst { it.id == id }, all.indexOfFirst { it.id == to }) } },
        onDrop = { saveOrder() },
    )

    LazyColumn(Modifier.fillMaxSize(), state) {
        if (!isEditing) {
            item {
                Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
                    list.description?.takeIf { it.isNotEmpty() }?.let {
                        Text(it, color = Theme.textPrimary, style = Theme.body)
                    }
                    Text(
                        listOfNotNull(
                            if (list.isActive) "Active" else "Inactive", "Featured".takeIf { list.isFeatured },
                            "${clips.size} of $CURATED_LIMIT clips",
                        ).joinToString(" · "),
                        color = Theme.textSecondary, style = Theme.body,
                    )
                    PrimaryButton("Add clip", enabled = clips.size < CURATED_LIMIT, onClick = onAdd)
                    SecondaryButton("Preview") { nav.open(CollectionRoute(list.id, list.name)) }
                    if (clips.isEmpty()) Text("No clips yet.", color = Theme.textSecondary, style = Theme.body)
                }
            }
        }
        itemsIndexed(clips, key = { _, clip -> clip.id }, contentType = { _, _ -> MOVABLE }) { index, clip ->
            if (isEditing) {
                EditableRow(
                    clip.id, clip.title, clip.byline, dragging,
                    onStep = { show { all -> all.moved(index, index + it) }; saveOrder() },
                    onRemove = { onRemove(clip) },
                )
            } else {
                LinkRow(clip.title, clip.byline, image = clip.picture) { nav.openClip(clip) }
                HorizontalDivider(color = Theme.border)
            }
        }
    }
}

@Composable
private fun CuratedForm(
    heading: String,
    action: String,
    initial: CuratedDetails,
    isNew: Boolean,
    onDismiss: () -> Unit,
    onSave: suspend (CuratedDetails) -> Unit,
) {
    var name by rememberSaveable { mutableStateOf(initial.name) }
    var description by rememberSaveable { mutableStateOf(initial.description) }
    var isFeatured by rememberSaveable { mutableStateOf(initial.isFeatured) }
    var isActive by rememberSaveable { mutableStateOf(initial.isActive) }
    FormDialog(
        heading, action, "Couldn't save the collection.", isComplete = name.isNotBlank(), onDismiss,
        onSave = { onSave(CuratedDetails(name.trim(), description.trim(), isFeatured, isActive)) },
        explain = { it.complaint },
    ) {
        FormField("Name", name, { name = it }, limit = 200)
        FormField("Description (optional)", description, { description = it }, limit = 1000, isLong = true)
        SwitchRow("Featured", null, isFeatured) { isFeatured = it }
        if (!isNew) SwitchRow("Shown on clpr", null, isActive) { isActive = it }
    }
}
