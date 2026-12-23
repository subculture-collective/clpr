package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
class AdminTag(
    val id: String,
    val slug: String,
    val displayName: String,
    val lane: String,
    val usageCount: Int,
    val suppressedAt: Instant?,
) {
    val detail
        get() = listOfNotNull(
            lane.replaceFirstChar(Char::uppercase), count(usageCount, "use"), "Hidden".takeIf { suppressedAt != null },
        ).joinToString(" · ")
}

/** Tags that match one of these are never made. */
@Serializable
class BlockedPattern(val id: String, val pattern: String, val reason: String?)

/** A tag people made that enough of them use to be offered to clpr's own tagging. */
@Serializable
class TagPromotion(val id: String, val tagSlug: String, val uniqueUsers: Int, val usageCount: Int)

@Serializable
private class AdminTags(val tags: List<AdminTag>?)

@Serializable
private class TagPromotions(val items: List<TagPromotion>?, val page: Int, val total: Int, val totalPages: Int)

suspend fun ApiClient.adminTags(): List<AdminTag> = get<AdminTags>("admin/tags").tags.orEmpty()

suspend fun ApiClient.blockedPatterns(): List<BlockedPattern> =
    get<Envelope<List<BlockedPattern>?>>("admin/tags/blacklist").data.orEmpty()

suspend fun ApiClient.tagPromotions(page: Int): Page<TagPromotion, Int> {
    val found = get<TagPromotions>("admin/tags/promotion-queue", "status" to "pending", "page" to "$page", "limit" to "50")
    return Page(found.items.orEmpty(), if (found.page < found.totalPages) page + 1 else null)
}

/** How many are waiting. */
suspend fun ApiClient.tagPromotionCount(): Int =
    get<TagPromotions>("admin/tags/promotion-queue", "status" to "pending", "limit" to "1").total

private enum class Which(val title: String) { Tags("Tags"), Patterns("Blocked patterns") }

@Composable
fun TagsAdminScreen(nav: Navigator) = Screen("Tags", nav::back) { modifier ->
    var which by rememberSaveable { mutableStateOf(Which.Tags) }
    Column(modifier.background(Theme.background)) {
        SegmentPicker(Which.entries, which, Which::title) { which = it }
        when (which) {
            Which.Tags -> TagList(nav.api)
            Which.Patterns -> PatternList(nav.api)
        }
    }
}

/** A name and what belongs to it, with one button beside them. */
@Composable
private fun RowWithButton(title: String, detail: String?, button: String, spoken: String, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
            Text(title, color = Theme.textPrimary, style = Theme.title)
            detail?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
        }
        TextButton(onClick, Modifier.semantics { contentDescription = spoken }) {
            Text(button, color = Theme.link, style = Theme.title)
        }
    }
    HorizontalDivider(color = Theme.border)
}

@Composable
private fun TagList(api: ApiClient) {
    val session = LocalSession.current
    var text by rememberSaveable { mutableStateOf("") }
    var hiding by remember { mutableStateOf<AdminTag?>(null) }
    val model = viewModel(key = "tags") { LoadedModel { api.adminTags() } }
    ReloadAfterDecisions { model.reload() }
    Loaded(model, "tags") { tags ->
        val found = tags.filter {
            it.displayName.contains(text, ignoreCase = true) || it.slug.contains(text, ignoreCase = true)
        }
        LazyColumn(Modifier.fillMaxSize()) {
            item { SearchBox("Filter tags", text, { text = it }) {} }
            if (found.isEmpty()) {
                item { Text("No tags match.", Modifier.padding(16.dp), Theme.textSecondary, style = Theme.body) }
            }
            items(found, AdminTag::id) { tag ->
                val isHidden = tag.suppressedAt != null
                val button = if (isHidden) "Restore" else "Hide"
                RowWithButton(tag.displayName, tag.detail, button, "$button ${tag.displayName}") {
                    if (!isHidden) {
                        hiding = tag
                    } else {
                        session.decide("Couldn't restore the tag.") {
                            api.text(Method.DELETE, "admin/tags/suppressions/${tag.id}")
                            session.show("Tag restored.")
                        }
                    }
                }
            }
        }
    }
    hiding?.let { HideTagForm(it) { hiding = null } }
}

@Composable
private fun HideTagForm(tag: AdminTag, onDismiss: () -> Unit) {
    val session = LocalSession.current
    var reason by rememberSaveable { mutableStateOf("") }
    FormDialog(
        "Hide tag", "Hide", "Couldn't hide the tag.", isComplete = reason.isNotBlank(), onDismiss,
        onSave = {
            session.api.text(
                Method.POST, "admin/tags/suppressions/${tag.id}", buildJsonObject { put("reason", reason.trim()) },
            )
            session.show("Tag hidden.")
            session.moderationVersion++
        },
        explain = { it.complaint },
    ) {
        Text(tag.displayName, color = Theme.textPrimary, style = Theme.title)
        FormField("Reason", reason, { reason = it }, limit = 500, isLong = true)
        Text("It stops showing on clpr. You can restore it here.", color = Theme.textSecondary, style = Theme.body)
    }
}

@Composable
private fun PatternList(api: ApiClient) {
    val session = LocalSession.current
    var isAdding by rememberSaveable { mutableStateOf(false) }
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    val model = viewModel(key = "blocked patterns") { LoadedModel { api.blockedPatterns() } }
    ReloadAfterDecisions { model.reload() }
    Loaded(model, "blocked patterns") { patterns ->
        LazyColumn(Modifier.fillMaxSize()) {
            item { PrimaryButton("Add pattern", Modifier.padding(16.dp)) { isAdding = true } }
            if (patterns.isEmpty()) {
                item { Text("No patterns are blocked.", Modifier.padding(16.dp), Theme.textSecondary, style = Theme.body) }
            }
            items(patterns, BlockedPattern::id) { pattern ->
                RowWithButton(
                    pattern.pattern, pattern.reason?.takeIf { it.isNotEmpty() }, "Delete",
                    "Delete pattern ${pattern.pattern}",
                ) {
                    confirmation = Confirmation(
                        "Delete the pattern ${pattern.pattern}?", "Tags that match it can be added again.",
                        "Delete", "Couldn't delete the pattern.",
                    ) {
                        api.text(Method.DELETE, "admin/tags/blacklist/${pattern.id}")
                        session.show("Pattern deleted.")
                    }
                }
            }
        }
    }
    if (isAdding) PatternForm { isAdding = false }
    Confirm(confirmation) { confirmation = null }
}

@Composable
private fun PatternForm(onDismiss: () -> Unit) {
    val session = LocalSession.current
    var pattern by rememberSaveable { mutableStateOf("") }
    var reason by rememberSaveable { mutableStateOf("") }
    FormDialog(
        "Add pattern", "Add", "Couldn't add the pattern.", isComplete = pattern.trim().length >= 2, onDismiss,
        onSave = {
            session.api.text(
                Method.POST, "admin/tags/blacklist",
                buildJsonObject {
                    put("pattern", pattern.trim())
                    if (reason.isNotBlank()) put("reason", reason.trim())
                },
            )
            session.show("Pattern added.")
            session.moderationVersion++
        },
        explain = { it.complaint },
    ) {
        FormField(
            "Pattern", pattern, { pattern = it }, limit = 50,
            keyboard = KeyboardOptions(autoCorrectEnabled = false),
        )
        FormField("Reason (optional)", reason, { reason = it }, limit = 500)
        Text(
            "* stands for any letters and ? for one, so spam* blocks spam and spammer.",
            color = Theme.textSecondary, style = Theme.body,
        )
    }
}

@Composable
fun TagPromotionScreen(nav: Navigator) {
    val api = nav.api
    val session = LocalSession.current
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    fun ask(promotion: TagPromotion, approve: Boolean) {
        val verb = if (approve) "approve" else "reject"
        confirmation = Confirmation(
            "${verb.replaceFirstChar(Char::uppercase)} ${promotion.tagSlug}?",
            if (approve) "clpr's tagging can then put it on clips." else "It leaves this list and stays a community tag.",
            verb.replaceFirstChar(Char::uppercase), "Couldn't $verb the tag.", isHarmful = !approve,
        ) {
            api.text(Method.POST, "admin/tags/promotion-queue/${promotion.id}/$verb")
            session.show(if (approve) "Tag approved." else "Tag rejected.")
        }
    }
    Screen("Tag promotion", nav::back) { modifier ->
        val model = viewModel { PagedListModel(TagPromotion::id) { page: Int? -> api.tagPromotions(page ?: 1) } }
        ReloadAfterDecisions(model::reload)
        PagedList(
            model,
            ListCopy(
                "promotions", "No pending promotions",
                "Community tags appear here once at least 3 people use them on at least 5 clips.",
            ),
            modifier,
            header = {
                Text(
                    "Review community tags that crossed the usage threshold. Approved tags become available for AI assignment.",
                    Modifier.padding(16.dp), Theme.textSecondary, style = Theme.body,
                )
            },
        ) { _, promotion ->
            Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
                Column(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
                    Text(promotion.tagSlug, color = Theme.textPrimary, style = Theme.title)
                    Text(
                        "${promotion.uniqueUsers} people · ${count(promotion.usageCount, "use")}",
                        color = Theme.textSecondary, style = Theme.body,
                    )
                }
                PrimaryButton(
                    "Approve", Modifier.semantics { contentDescription = "Approve ${promotion.tagSlug}" },
                ) { ask(promotion, approve = true) }
                SecondaryButton(
                    "Reject", Modifier.semantics { contentDescription = "Reject ${promotion.tagSlug}" },
                ) { ask(promotion, approve = false) }
            }
        }
    }
    Confirm(confirmation) { confirmation = null }
}
