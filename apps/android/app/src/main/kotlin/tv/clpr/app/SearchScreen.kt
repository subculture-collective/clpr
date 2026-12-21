package tv.clpr.app

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.cancel

/** [parameter] is the API's query parameter. */
enum class SearchScope(val parameter: String, val label: String, val emptyAdvice: String) {
    Everything("q", "Everything", "Check the spelling or try fewer words."),

    /** Clips whose transcript contains exactly these words, in this order. */
    Said("said", "Said in clip", "No transcript has those exact words. Try fewer words."),
}

class SearchModel(private val api: ApiClient) : ViewModel() {
    var text by mutableStateOf("")
        private set
    var scope by mutableStateOf(SearchScope.Everything)
        private set
    /** Null when there is nothing to search for. */
    var results by mutableStateOf<PagedListModel<Clip, Int>?>(null)
        private set

    fun edit(text: String) {
        this.text = text
        if (text.isEmpty()) submit()
    }

    fun choose(scope: SearchScope) {
        if (scope == this.scope) return
        this.scope = scope
        submit()
    }

    /** Replaces the last search, cancelling its requests. */
    fun submit() {
        results?.viewModelScope?.cancel()
        // The API accepts phrases of up to 200 characters.
        val query = text.trim().take(200)
        val scope = scope
        results = if (query.isEmpty()) null else PagedListModel(Clip::id) { api.search(query, scope, it ?: 1) }
    }

    override fun onCleared() {
        results?.viewModelScope?.cancel()
    }
}

@Composable
fun SearchScreen(model: SearchModel, onOpen: (Clip) -> Unit) = Screen("Search") { modifier ->
    Column(modifier) {
        SearchField(model)
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(16.dp)) {
            SearchScope.entries.forEach { scope ->
                SegmentedButton(scope == model.scope, { model.choose(scope) }, RectangleShape, icon = {}) {
                    Text(scope.label, style = Theme.body)
                }
            }
        }
        val results = model.results
        if (results == null) {
            Message("Find a clip", "Search titles, creators and categories, or the exact words someone said.")
        } else {
            // A new search starts at the top.
            key(results) {
                ClipList(results, ListCopy("clips", "No clips found", model.scope.emptyAdvice), onOpen = onOpen)
            }
        }
    }
}

@Composable
private fun SearchField(model: SearchModel) {
    val focus = LocalFocusManager.current
    OutlinedTextField(
        model.text, model::edit,
        Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        textStyle = Theme.body,
        label = { Text("Search clips", style = Theme.body) },
        trailingIcon = {
            if (model.text.isNotEmpty()) {
                IconButton({ model.edit("") }) { Icon(painterResource(R.drawable.ic_clear), "Clear search") }
            }
        },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions { focus.clearFocus(); model.submit() },
        singleLine = true,
        shape = RectangleShape,
    )
}

/** The transcript excerpt with matched words emphasized. The API marks each match with U+E000 and U+E001. */
val Clip.excerpt: AnnotatedString?
    get() = transcriptSnippet?.takeIf { it.isNotEmpty() }?.let { snippet ->
        buildAnnotatedString {
            snippet.split('\uE000').forEachIndexed { index, part ->
                val end = part.indexOf('\uE001')
                if (index > 0 && end >= 0) {
                    withStyle(SpanStyle(Theme.textPrimary, textDecoration = TextDecoration.Underline)) {
                        append(part.take(end))
                    }
                }
                append(part.drop(if (index > 0) end + 1 else 0).replace("\uE001", ""))
            }
        }
    }
