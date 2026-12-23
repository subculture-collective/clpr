package tv.clpr.app

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.viewmodel.compose.viewModel

/** Picks one clip from the newest ones, or from what a search finds. It closes before [onChoose] runs. */
@Composable
fun ClipPicker(heading: String, api: ApiClient, onDismiss: () -> Unit, onChoose: (Clip) -> Unit) {
    var text by rememberSaveable { mutableStateOf("") }
    val model = viewModel(key = "clip picker") {
        ChoiceListModel("", Clip::id) { search: String, page: Int? -> api.clipsMatching(search, page ?: 1) }
    }
    // The words are forgotten when the picker closes, and the list it found has to go with them.
    LaunchedEffect(Unit) { if (model.choice != text.trim()) model.choose(text.trim()) }
    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Screen(heading, onDismiss) { modifier ->
            Column(modifier) {
                SearchBox("Search clips", text, { text = it; if (it.isEmpty()) model.choose("") }) {
                    model.choose(text.trim())
                }
                PagedList(model.list, ListCopy("clips", "No clips found", "Check the spelling or try fewer words.")) { _, clip ->
                    LinkRow(clip.title, clip.byline, image = clip.picture) {
                        onDismiss()
                        onChoose(clip)
                    }
                }
            }
        }
    }
}
