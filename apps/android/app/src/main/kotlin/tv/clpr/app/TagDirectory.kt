package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay

/** What the tag directory starts with. [groups] are the top of the tag tree. */
class TagOverview(val trending: List<ClipTag>, val popular: List<ClipTag>, val groups: List<ClipTag>)

suspend fun ApiClient.tagOverview(): TagOverview = coroutineScope {
    val trending = async { get<TagResponse>("tags", "sort" to "trending", "limit" to "16").tags.orEmpty() }
    val groups = async { get<TagResponse>("tags/tree").tags.orEmpty() }
    // A tag is listed once: the popular ones leave out what is already trending.
    val rising = trending.await().asChips()
    val shown = rising.map(ClipTag::label).toSet()
    TagOverview(rising, popularTags().asChips().filter { it.label !in shown }, groups.await())
}

suspend fun ApiClient.tagGroup(slug: String): List<ClipTag> =
    get<TagResponse>("tags/tree", "root" to slug, "limit" to "500").tags.orEmpty().flatMap { it.children.orEmpty() }

suspend fun ApiClient.searchTags(text: String, limit: Int = 40): List<ClipTag> =
    get<TagResponse>("tags/search", "q" to text, "limit" to "$limit").tags.orEmpty().asChips()

private fun List<ClipTag>.asChips() = filter { it.isChip }.uniqueByLabel()

/** Tags: search, what is trending and popular, and every group of them. */
@Composable
fun TagDirectory(api: ApiClient, modifier: Modifier, onOpen: (Any) -> Unit) {
    var text by rememberSaveable { mutableStateOf("") }
    val typed = text.trim()
    val open = { tag: ClipTag -> onOpen(TagRoute(tag.slug, tag.label)) }
    Column(modifier) {
        OutlinedTextField(
            text, { text = it },
            Modifier.fillMaxWidth().padding(horizontal = 16.dp),
            textStyle = Theme.body,
            label = { Text("Search tags", style = Theme.body) },
            trailingIcon = {
                if (text.isNotEmpty()) {
                    IconButton({ text = "" }) { Icon(painterResource(R.drawable.ic_clear), "Clear search") }
                }
            },
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            singleLine = true,
            shape = RectangleShape,
        )
        if (typed.length >= 2) {
            val found = viewModel(key = "tags $typed") { LoadedModel { delay(300); api.searchTags(typed) } }
            Loaded(found, "tags") { tags ->
                Column(Modifier.verticalScroll(rememberScrollState()).padding(top = 8.dp)) {
                    if (tags.isEmpty()) {
                        Text(
                            "No tags match “$typed”.", Modifier.padding(16.dp),
                            Theme.textSecondary, style = Theme.body,
                        )
                    } else {
                        Chips(tags, open)
                    }
                }
            }
            return@Column
        }
        val overview = viewModel(key = "overview") { LoadedModel { api.tagOverview() } }
        Loaded(overview, "tags") { found ->
            Column(Modifier.verticalScroll(rememberScrollState())) {
                if (found.trending.isNotEmpty()) {
                    ListHeading("Trending this week")
                    Chips(found.trending, open)
                }
                if (found.popular.isNotEmpty()) {
                    ListHeading("Popular tags")
                    Chips(found.popular, open)
                }
                if (found.groups.isNotEmpty()) ListHeading("Tag groups")
                found.groups.forEach { group ->
                    LinkRow(group.label, group.childCount?.let { count(it, "tag") }) {
                        onOpen(TagGroupRoute(group.slug, group.label))
                    }
                    HorizontalDivider(color = Theme.border)
                }
            }
        }
    }
}

@Composable
private fun Chips(tags: List<ClipTag>, onOpen: (ClipTag) -> Unit) {
    FlowRow(
        Modifier.fillMaxWidth().padding(16.dp, 0.dp),
        Arrangement.spacedBy(8.dp),
        Arrangement.spacedBy(8.dp),
    ) {
        tags.forEach { tag ->
            val label = listOfNotNull(tag.label, tag.usageCount?.let { count(it, "clip") }).joinToString(", ")
            Text(
                tag.label,
                Modifier.background(Theme.surface).clickable(role = Role.Button) { onOpen(tag) }
                    .heightIn(min = 48.dp).wrapContentHeight().padding(horizontal = 12.dp)
                    .clearAndSetSemantics { contentDescription = "Tag, $label" },
                Theme.textPrimary, style = Theme.body,
            )
        }
    }
}

/** The tags under one group of the tree. */
@Composable
fun TagGroupScreen(slug: String, label: String, api: ApiClient, onBack: () -> Unit, onOpen: (Any) -> Unit) =
    Screen(label, onBack) { modifier ->
        PagedList(
            viewModel { PagedListModel(ClipTag::slug) { _: Int? -> Page(api.tagGroup(slug), null) } },
            ListCopy("tags", "No tags here", "Nothing is filed under $label yet."), modifier,
        ) { _, tag ->
            LinkRow(tag.label, tag.usageCount?.let { count(it, "clip") }) { onOpen(TagRoute(tag.slug, tag.label)) }
        }
    }
