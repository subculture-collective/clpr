package tv.clpr.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class SearchModel(
    private val api: ApiClient,
    saved: List<SearchRequest> = emptyList(),
    private val save: (List<SearchRequest>) -> Unit = {},
) : ViewModel() {
    /** What is typed, and how the next search is narrowed. */
    var request by mutableStateOf(SearchRequest())
        private set
    /** The words of the search on screen. */
    var searched by mutableStateOf("")
        private set
    /** Null when there is nothing to search for. */
    var results by mutableStateOf<PagedListModel<SearchHit, Int>?>(null)
        private set
    var saved by mutableStateOf(saved)
        private set
    /** How many results the search on screen found, once it has answered. */
    var total by mutableStateOf<Int?>(null)
        private set

    fun edit(text: String) {
        request = request.copy(text = text)
        if (text.isEmpty()) submit()
    }

    /** Narrows the search differently, or opens a saved one. */
    fun choose(next: SearchRequest) {
        if (next == request) return
        request = next
        submit()
    }

    /** Replaces the last search, cancelling its requests. */
    fun submit() {
        results?.viewModelScope?.cancel()
        // The API accepts phrases of up to 200 characters.
        val search = request.copy(text = request.text.trim().take(200))
        searched = search.text
        total = null
        results = if (search.text.isEmpty()) {
            null
        } else {
            PagedListModel(SearchHit::key) { page: Int? -> api.search(search, page ?: 1) { total = it } }
        }
    }

    /** The words as typed now, so a saved search matches what is on screen. */
    val current get() = request.copy(text = searched).unnamed

    val isSaved get() = current.let { search -> saved.any { it.unnamed == search } }

    fun save(name: String) {
        val kept = current.copy(name = name.trim().take(100).ifEmpty { null })
        keep((listOf(kept) + saved.filter { it.unnamed != kept.unnamed }).take(50))
    }

    fun unsave() = keep(saved.filter { it.unnamed != current })

    fun forget(search: SearchRequest) = keep(saved - search)

    fun forgetAll() = keep(emptyList())

    private fun keep(searches: List<SearchRequest>) {
        saved = searches
        save(searches)
    }

    override fun onCleared() {
        results?.viewModelScope?.cancel()
    }
}

@Composable
fun SearchScreen(model: SearchModel, onOpen: (Any) -> Unit, onOpenClip: (Clip) -> Unit) = Screen("Search") { modifier ->
    val api = LocalSession.current.api
    var isFiltering by rememberSaveable { mutableStateOf(false) }
    val request = model.request
    val typed = request.text.trim()
    // Suggestions are for words that haven't been searched yet.
    val isTyping = request.scope == SearchScope.Everything && typed.length >= 2 && typed != model.searched
    val suggestions by produceState(emptyList<Suggestion>(), typed, isTyping) {
        value = emptyList()
        if (!isTyping) return@produceState
        delay(300)
        value = try {
            api.suggestions(typed)
        } catch (_: ApiError) {
            emptyList()
        }
    }

    Column(modifier) {
        SearchField(model)
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(16.dp, 8.dp)) {
            SearchScope.entries.forEach { scope ->
                SegmentedButton(scope == request.scope, { model.choose(request.copy(scope = scope)) }, RectangleShape, icon = {}) {
                    Text(scope.label, style = Theme.body)
                }
            }
        }
        val results = model.results
        when {
            isTyping && suggestions.isNotEmpty() -> Suggestions(suggestions) {
                model.edit(it)
                model.submit()
            }
            results == null -> SearchStart(model)
            // A new search starts at the top.
            else -> key(results) {
                // The controls scroll with the results, which large text leaves no room to keep in place.
                ResultList(results, request, onOpen, onOpenClip) { ResultControls(model) { isFiltering = true } }
            }
        }
    }
    if (isFiltering) {
        val options = viewModel(key = "filters") { LoadedModel { api.filterOptions() } }
        SearchFilterSheet(options, request, model::choose) { isFiltering = false }
    }
}

@Composable
private fun SearchField(model: SearchModel) {
    val focus = LocalFocusManager.current
    val text = model.request.text
    OutlinedTextField(
        text, model::edit,
        Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        textStyle = Theme.body,
        label = { Text("Search clips", style = Theme.body) },
        trailingIcon = {
            if (text.isNotEmpty()) {
                IconButton({ model.edit("") }) { Icon(painterResource(R.drawable.ic_clear), "Clear search") }
            }
        },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions { focus.clearFocus(); model.submit() },
        singleLine = true,
        shape = RectangleShape,
    )
}

@Composable
private fun Suggestions(suggestions: List<Suggestion>, onChoose: (String) -> Unit) {
    val focus = LocalFocusManager.current
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        suggestions.forEach { suggestion ->
            LinkRow(suggestion.words, suggestion.kind) {
                focus.clearFocus()
                onChoose(suggestion.words)
            }
            HorizontalDivider(color = Theme.border)
        }
    }
}

/** What to search for before anything is typed: saved, recent and trending searches. */
@Composable
private fun SearchStart(model: SearchModel) {
    val session = LocalSession.current
    // Both lists are extras, so one that can't load is left out.
    var recent by remember { mutableStateOf(emptyList<String>()) }
    LaunchedEffect(session.isSignedIn) {
        recent = try {
            if (session.isSignedIn) session.api.searchHistory() else emptyList()
        } catch (_: ApiError) {
            emptyList()
        }
    }
    val trending by produceState(emptyList<String>()) {
        value = try {
            session.api.trendingSearches()
        } catch (_: ApiError) {
            emptyList()
        }
    }
    var isClearing by rememberSaveable { mutableStateOf(false) }
    var isClearingRecent by rememberSaveable { mutableStateOf(false) }
    val search = { text: String ->
        model.edit(text)
        model.submit()
    }

    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Column(Modifier.fillMaxWidth().padding(24.dp), Arrangement.spacedBy(12.dp), Alignment.CenterHorizontally) {
            Text("Find a clip", Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
            Text(
                "Search titles, creators and categories, or the exact words someone said.",
                color = Theme.textSecondary, style = Theme.body,
            )
        }
        if (model.saved.isNotEmpty()) {
            ListHeading("Saved searches") { ClearAll("Clear saved searches") { isClearing = true } }
            model.saved.forEach { saved ->
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        // A named search still says what it searches for.
                        val words = saved.name?.let { "“${saved.text}”" }
                        val detail = listOfNotNull(words, saved.summary.ifEmpty { null }).joinToString(" · ")
                        LinkRow(saved.name ?: saved.text, detail.ifEmpty { null }) { model.choose(saved.unnamed) }
                    }
                    IconButton({ model.forget(saved) }) {
                        Icon(painterResource(R.drawable.ic_clear), "Remove saved search ${saved.name ?: saved.text}", tint = Theme.textSecondary)
                    }
                }
                HorizontalDivider(color = Theme.border)
            }
        }
        // Words are listed once, in the first list that has them.
        val saved = model.saved.map { it.text }.toSet()
        val searched = recent - saved
        val others = trending - saved - recent.toSet()
        if (searched.isNotEmpty()) {
            ListHeading("Recent searches") { ClearAll("Clear recent searches") { isClearingRecent = true } }
            Words(searched, search)
        }
        if (others.isNotEmpty()) {
            ListHeading("Trending searches")
            Words(others, search)
        }
    }
    if (isClearing) {
        ConfirmDialog(
            "Clear saved searches?", "This removes every saved search from this device.", "Clear all",
            onConfirm = model::forgetAll, onDismiss = { isClearing = false },
        )
    }
    if (isClearingRecent) {
        ConfirmDialog(
            "Clear recent searches?", "This removes them here and on clpr.tv.", "Clear all",
            onDismiss = { isClearingRecent = false },
        ) {
            session.perform("clear your recent searches", "Couldn't clear your recent searches.") {
                session.api.text(Method.DELETE, "search/history")
                recent = emptyList()
            }
        }
    }
}

@Composable
private fun ClearAll(description: String, onClick: () -> Unit) {
    TextButton(onClick, Modifier.heightIn(min = 48.dp).semantics { contentDescription = description }) {
        Text("Clear all", Modifier.clearAndSetSemantics {}, Theme.link, style = Theme.title)
    }
}

@Composable
private fun Words(words: List<String>, onSearch: (String) -> Unit) = words.forEach { text ->
    Text(
        text,
        Modifier.fillMaxWidth().clickable { onSearch(text) }.heightIn(min = 48.dp)
            .padding(horizontal = 16.dp).wrapContentHeight(),
        Theme.link, style = Theme.body,
    )
}

@Composable
fun ListHeading(title: String, trailing: @Composable () -> Unit = {}) {
    FlowRow(
        Modifier.fillMaxWidth().padding(16.dp, 24.dp, 4.dp, 8.dp),
        Arrangement.SpaceBetween,
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, Modifier.semantics { heading() }, Theme.textSecondary, style = Theme.title)
        trailing()
    }
}

@Composable
private fun ResultControls(model: SearchModel, onFilter: () -> Unit) {
    val request = model.request
    FlowRow(Modifier.fillMaxWidth().padding(horizontal = 4.dp), Arrangement.SpaceBetween) {
        if (request.scope == SearchScope.Everything) {
            SortMenu(
                request.type.label,
                listOf(SearchType.entries.map { MenuChoice(it.label, it == request.type) { model.choose(request.copy(type = it)) } }),
                name = "Show",
            )
        }
        if (request.narrowsClips) {
            SortMenu(
                request.sort.label,
                listOf(SearchSort.entries.map { MenuChoice(it.label, it == request.sort) { model.choose(request.copy(sort = it)) } }),
            )
            val count = request.filterNames.size
            TextButton(onFilter, Modifier.heightIn(min = 48.dp)) {
                Text(if (count == 0) "Filters" else "Filters ($count)", color = Theme.link, style = Theme.title)
            }
        }
        var isNaming by rememberSaveable { mutableStateOf(false) }
        val isSaved = model.isSaved
        TextButton({ if (isSaved) model.unsave() else isNaming = true }, Modifier.heightIn(min = 48.dp)) {
            Text(if (isSaved) "Remove saved search" else "Save search", color = Theme.link, style = Theme.title)
        }
        if (isNaming) SaveSearchDialog(onDismiss = { isNaming = false }, onSave = model::save)
    }
    model.total?.takeIf { it > 0 }?.let {
        Text(
            count(it, "result"), Modifier.padding(horizontal = 16.dp), Theme.textTertiary, style = Theme.data,
        )
    }
    if (request.narrowsClips && request.filterNames.isNotEmpty()) {
        ActiveFilters(request.filterNames, { model.choose(request.without(it)) }) { model.choose(request.withoutFilters()) }
    }
}

@Composable
private fun SaveSearchDialog(onDismiss: () -> Unit, onSave: (String) -> Unit) {
    var name by rememberSaveable { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton({ onDismiss(); onSave(name) }) { Text("Save", color = Theme.link, style = Theme.title) }
        },
        dismissButton = { TextButton(onDismiss) { Text("Cancel", color = Theme.link, style = Theme.title) } },
        title = { Text("Save search", style = Theme.title) },
        text = {
            OutlinedTextField(
                name, { name = it }, label = { Text("Name (optional)", style = Theme.body) },
                singleLine = true, shape = RectangleShape,
            )
        },
        shape = RectangleShape,
        containerColor = Theme.surface,
    )
}

@Composable
private fun ResultList(
    results: PagedListModel<SearchHit, Int>,
    request: SearchRequest,
    onOpen: (Any) -> Unit,
    onOpenClip: (Clip) -> Unit,
    controls: @Composable () -> Unit,
) {
    val api = LocalSession.current.api
    val scope = rememberCoroutineScope()
    val type = request.shown
    val kind = if (type == SearchType.All) "results" else type.label.lowercase()
    val advice = if (request.filterNames.isNotEmpty()) "Change or clear the filters." else request.scope.emptyAdvice
    // Creator pages are for streamers. Anyone else has a profile.
    val openPerson: (SearchPerson) -> Unit = { person ->
        scope.launch {
            val id = person.twitchId
            val streams = id != null && try {
                api.creator(id)
                true
            } catch (error: ApiError) {
                !error.isMissing
            }
            if (streams) onOpen(ClipCollection(ClipCollection.Kind.Creator, id.orEmpty(), person.displayName))
            else onOpen(UserRoute(person.username))
        }
    }
    PagedList(
        results, ListCopy(kind, if (type == SearchType.All) "Nothing found" else "No $kind found", advice),
        heading = if (type == SearchType.All) {
            // "Clips" alone is the name of the first tab.
            { if (it.kind == SearchType.Clips) "Matching clips" else it.kind.label }
        } else {
            null
        },
        header = { Column { controls() } },
    ) { _, hit ->
        when (hit) {
            is SearchHit.Found -> ClipRow(hit.clip, rank = null) { onOpenClip(hit.clip) }
            is SearchHit.Person -> LinkRow(
                hit.person.displayName, "@${hit.person.username} · ${count(hit.person.karmaPoints, "uppie")}",
                portrait = RowImage(hit.person.avatarUrl), note = hit.person.bio?.ifBlank { null },
            ) { openPerson(hit.person) }
            is SearchHit.Game -> LinkRow(hit.game.name, count(hit.game.clipCount, "clip")) {
                onOpen(ClipCollection(ClipCollection.Kind.Category, hit.game.id, hit.game.name))
            }
            // A tag can share its name and count with a category.
            is SearchHit.Tag -> LinkRow(
                hit.tag.label, listOfNotNull("Tag", hit.tag.usageCount?.let { count(it, "clip") }).joinToString(" · "),
            ) {
                onOpen(TagRoute(hit.tag.slug, hit.tag.label))
            }
        }
    }
}

@Composable
private fun SearchFilterSheet(
    options: LoadedModel<FilterOptions>,
    request: SearchRequest,
    onChoose: (SearchRequest) -> Unit,
    onDismiss: () -> Unit,
) {
    FilterSheet(options, request.filterNames.isNotEmpty(), { onChoose(request.withoutFilters()) }, onDismiss) { found ->
        val ages = SearchAge.entries.filter { it != SearchAge.Any }.map { FeedChoice.Named(it.name, it.label) }
        val age = ages.find { it.id == request.age.name }
        FilterRow("Time", SearchAge.Any.label, age, ages) { chosen ->
            onChoose(request.copy(age = chosen?.let { SearchAge.valueOf(it.id) } ?: SearchAge.Any))
        }
        FilterRow("Category", "Any category", request.category, found.categories) { onChoose(request.copy(category = it)) }
        FilterRow("Language", "Any language", request.language, found.languages) { onChoose(request.copy(language = it)) }
    }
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
