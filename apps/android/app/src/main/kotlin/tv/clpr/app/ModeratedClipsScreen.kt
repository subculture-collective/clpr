package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Takes a clip off clpr. The API has no way to bring it back. */
suspend fun ApiClient.removeClip(id: String, reason: String) {
    text(
        Method.PUT, "clips/$id",
        buildJsonObject {
            put("is_removed", true)
            put("removed_reason", reason.ifEmpty { "Removed by a moderator" })
        },
    )
}

/** Every clip, newest first, or the ones a search finds. */
suspend fun ApiClient.clipsMatching(text: String, page: Int): Page<Clip, Int> {
    if (text.isEmpty()) return clips(page)
    val found = search(SearchRequest(text, type = SearchType.Clips), page)
    return Page(found.items.filterIsInstance<SearchHit.Found>().map { it.clip }, found.next)
}

private enum class Shown(val title: String) { Flagged("Flagged"), All("All clips") }

/** The flagged clips, and every other clip to search and remove. */
@Composable
fun ModeratedClipsScreen(nav: Navigator) = Screen("Clip moderation", nav::back) { modifier ->
    var shown by rememberSaveable { mutableStateOf(Shown.Flagged) }
    Column(modifier.background(Theme.background)) {
        SegmentPicker(Shown.entries, shown, { it.title }) { shown = it }
        when (shown) {
            Shown.Flagged -> ReviewQueue(FlaggedType.Clip, nav)
            Shown.All -> ClipsToRemove(nav)
        }
    }
}

@Composable
private fun ClipsToRemove(nav: Navigator) {
    val api = nav.api
    var text by rememberSaveable { mutableStateOf("") }
    var removing by remember { mutableStateOf<Clip?>(null) }
    var removed by rememberSaveable { mutableStateOf(listOf<String>()) }
    val model = viewModel(key = "clips to remove") {
        ChoiceListModel("", Clip::id) { search: String, page: Int? ->
            api.clipsMatching(search, page ?: 1)
        }
    }
    SearchBox("Search clips", text, { text = it; if (it.isEmpty()) model.choose("") }) { model.choose(text.trim()) }
    PagedList(model.list, ListCopy("clips", "No clips found", "Check the spelling or try fewer words.")) { _, clip ->
        if (clip.id !in removed) {
            Column {
                ClipRow(clip, rank = null, hasActions = false) { nav.openClip(clip) }
                SecondaryButton(
                    "Remove clip",
                    Modifier.padding(16.dp, 0.dp, 16.dp, 16.dp).semantics { contentDescription = "Remove ${clip.title}" },
                ) { removing = clip }
            }
        }
    }
    removing?.let { clip -> RemoveClipDialog(clip, { removing = null }) { removed = removed + clip.id } }
}

@Composable
private fun RemoveClipDialog(clip: Clip, onDismiss: () -> Unit, onDone: () -> Unit) {
    val session = LocalSession.current
    var reason by rememberSaveable { mutableStateOf("") }
    FormDialog(
        "Remove clip", "Remove", "Couldn't remove the clip.", isComplete = true, onDismiss,
        onSave = {
            session.api.removeClip(clip.id, reason.trim())
            session.show("Clip removed.")
            session.moderationVersion++
            onDone()
        },
    ) {
        Text(clip.title, color = Theme.textPrimary, style = Theme.title)
        FormField("Reason (optional)", reason, { reason = it }, limit = 500, isLong = true)
        Text(
            "It disappears from clpr for everyone. You can't bring it back.",
            color = Theme.textSecondary, style = Theme.body,
        )
    }
}
