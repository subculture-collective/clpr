package tv.clpr.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable

@Serializable
class ClipTag(
    val name: String,
    val slug: String,
    val lane: String?,
    val displayName: String?,
    val usageCount: Int? = null,
    /** In the tag tree: how many tags are under this one. */
    val childCount: Int? = null,
    val children: List<ClipTag>? = null,
    val id: String? = null,
) {
    /** The name without the prefix some are stored with, like "Language: ". */
    val label get() = displayName?.takeIf { it.isNotEmpty() } ?: name.withoutTagPrefix()

    /** Length and language tags describe a clip but aren't shown as its tags. */
    val isChip: Boolean
        get() {
            val kind = lane ?: when {
                slug.startsWith("duration/") -> "duration"
                slug.startsWith("lang/") -> "language"
                else -> "community"
            }
            return kind != "duration" && kind != "language"
        }
}

private val storedPrefix =
    Regex("^((taxonomy|content|game|language|lang|duration|community|streamer):\\s*)+", RegexOption.IGNORE_CASE)

fun String.withoutTagPrefix() = replace(storedPrefix, "")

/** One tag for each name a person would read, keeping the first. */
fun List<ClipTag>.uniqueByLabel() = distinctBy { it.label.lowercase().filter(Char::isLetterOrDigit) }

/** The API sends null for some empty lists. */
@Serializable
class TagResponse(val tags: List<ClipTag>?)

suspend fun ApiClient.popularTags(): List<ClipTag> =
    get<TagResponse>("tags", "sort" to "popularity", "limit" to "100").tags.orEmpty()

suspend fun ApiClient.tagsOfClip(id: String): List<ClipTag> =
    get<TagResponse>("clips/$id/tags").tags.orEmpty().filter { it.isChip }.uniqueByLabel()

suspend fun ApiClient.relatedClips(id: String): List<Clip> =
    get<Envelope<List<Clip>?>>("clips/$id/related", "limit" to "6").data.orEmpty()

/** The clips that carry one tag, with the feed's sorts. */
@Composable
fun TagScreen(slug: String, label: String, api: ApiClient, onBack: () -> Unit, onOpen: (Clip) -> Unit) =
    Screen(label, onBack) { modifier ->
        val model = viewModel { FeedModel(api, FeedChoice(tag = FeedChoice.Named(slug, label))) }
        Column(modifier) {
            SortBar(model.choice, model::choose)
            ClipPages(model, onOpen, empty = ListCopy("clips", "No clips here", "Try another sort or a longer time."))
        }
    }

/** A clip's tags and related clips, under its details. */
@Composable
fun ClipExtras(tags: List<ClipTag>, related: List<Clip>, onOpenTag: (ClipTag) -> Unit, onOpenClip: (Clip) -> Unit) {
    if (tags.isNotEmpty()) {
        Column {
            SectionHeading("Tags", Modifier.padding(vertical = 4.dp))
            tags.forEach { tag ->
                Text(
                    tag.label,
                    Modifier.fillMaxWidth().clickable(role = Role.Button) { onOpenTag(tag) }
                        .heightIn(min = 48.dp).wrapContentHeight()
                        .clearAndSetSemantics { contentDescription = "Tag, ${tag.label}" },
                    Theme.link, style = Theme.body,
                )
            }
        }
    }
    if (related.isNotEmpty()) {
        Column {
            SectionHeading("Related clips", Modifier.padding(vertical = 4.dp))
            related.forEach { clip ->
                Box(Modifier.reachingPast(16.dp)) { ClipRow(clip, rank = null, hasActions = false) { onOpenClip(clip) } }
            }
        }
    }
}

/** Takes [edge] more on each side than the padded column around it, so a clip's picture spans the screen. */
private fun Modifier.reachingPast(edge: Dp) = layout { measurable, constraints ->
    val width = constraints.maxWidth + edge.roundToPx() * 2
    val placed = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
    layout(constraints.maxWidth, placed.height) { placed.place(-edge.roundToPx(), 0) }
}

@Composable
private fun SectionHeading(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.semantics { heading() }, Theme.textSecondary, style = Theme.title)
}
