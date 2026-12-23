package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.math.roundToInt
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

@Serializable
data class FlaggedItem(
    val id: String,
    val contentType: String,
    val contentId: String,
    val reason: String,
    val priority: Int,
    val status: String,
    val reportCount: Int? = null,
    val autoFlagged: Boolean? = null,
    val confidenceScore: Double? = null,
    val createdAt: Instant,
    val contentExcerpt: String? = null,
    val contentAuthor: String? = null,
    val contentUrl: String? = null,
) {
    /** The clip that a flagged comment is on, from a link like "/clip/<id>#comment-<id>". */
    val commentClipId
        get() = contentUrl.takeIf { contentType == "comment" }?.substringBefore('#')?.substringAfterLast('/')
            ?.takeIf(String::isNotEmpty)

    val badges: String
        get() = listOfNotNull(
            contentType.replaceFirstChar(Char::uppercase),
            "Priority $priority",
            if (autoFlagged == true) {
                "Auto-flagged" + confidenceScore?.let { " (${(it * 100).roundToInt()}%)" }.orEmpty()
            } else {
                null
            },
            reportCount?.takeIf { it > 0 }?.let { if (it == 1) "1 report" else "$it reports" },
        ).joinToString(" · ")

    val removesContent get() = contentType == "clip" || contentType == "comment"
}

@Serializable
data class ReviewStats(
    val totalPending: Int, val totalApproved: Int, val totalRejected: Int, val highPriorityCount: Int,
) {
    val summary
        get() = "$totalPending pending · $highPriorityCount high priority · $totalApproved approved · " +
            "$totalRejected rejected"
}

@Serializable
data class BulkResult(val processed: Int, val total: Int) {
    fun message(outcome: String): String {
        val skipped = total - processed
        val why = if (skipped == 1) "it was" else "they were"
        return "$processed of $total items $outcome." +
            if (skipped > 0) " $skipped skipped because $why no longer pending." else ""
    }
}

enum class ReviewStatus { Pending, Approved, Rejected, Escalated }

enum class FlaggedType { All, Comment, Clip, User, Submission }

/** The API sends the 50 most pressing items. */
suspend fun ApiClient.flagged(status: ReviewStatus, type: FlaggedType): List<FlaggedItem> {
    val query = listOfNotNull(
        "status" to status.name.lowercase(),
        "limit" to "50",
        if (type == FlaggedType.All) null else "type" to type.name.lowercase(),
    )
    return get<Envelope<List<FlaggedItem>?>>("admin/moderation/queue", *query.toTypedArray()).data.orEmpty()
}

suspend fun ApiClient.reviewStats(): ReviewStats = get<Envelope<ReviewStats>>("admin/moderation/queue/stats").data

suspend fun ApiClient.approveFlagged(id: String) {
    text(Method.POST, "admin/moderation/$id/approve")
}

suspend fun ApiClient.rejectFlagged(id: String, reason: String) {
    text(Method.POST, "admin/moderation/$id/reject", buildJsonObject { if (reason.isNotEmpty()) put("reason", reason) })
}

/** [action] is "approve" or "reject". */
suspend fun ApiClient.decideFlagged(ids: List<String>, action: String): BulkResult = send(
    Method.POST, "admin/moderation/bulk",
    buildJsonObject {
        putJsonArray("item_ids") { ids.forEach { add(it) } }
        put("action", action)
    },
)

private data class QueueFilter(val status: ReviewStatus, val type: FlaggedType)

/** Content that was flagged. [only] is set on the Comments screen. */
@Composable
fun ReviewQueueScreen(only: FlaggedType?, nav: Navigator) =
    Screen(only?.let { "${it.name}s" } ?: "Review queue", nav::back) { modifier ->
        Column(modifier.background(Theme.background)) { ReviewQueue(only, nav) }
    }

/** The queue without a title bar, so the Clips screen can show it too. */
@Composable
fun ReviewQueue(only: FlaggedType?, nav: Navigator) {
    val api = nav.api
    val session = LocalSession.current
    val model = viewModel(key = "queue ${only?.name}") {
        ChoiceListModel(
            QueueFilter(ReviewStatus.Pending, only ?: FlaggedType.All), FlaggedItem::id,
        ) { filter: QueueFilter, _: Int? -> Page(api.flagged(filter.status, filter.type), null) }
    }
    val stats = viewModel(key = "queue stats") { LoadedModel { api.reviewStats() } }
    ReloadAfterDecisions {
        model.list.reload()
        stats.reload(isQuiet = true)
    }
    val filter = model.choice
    // Null unless several items are being chosen. It starts over with the list it was chosen from.
    var chosen by remember(filter, session.moderationVersion) { mutableStateOf<Set<String>?>(null) }
    var rejecting by remember { mutableStateOf<FlaggedItem?>(null) }
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    val items = model.list.items.orEmpty()

    SegmentPicker(ReviewStatus.entries, filter.status, { it.name }) { model.choose(filter.copy(status = it)) }
    if (only == null) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            ChoiceRow("Content", FlaggedType.entries, filter.type, { it.name }) { model.choose(filter.copy(type = it)) }
        }
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
        Text(stats.value?.summary.orEmpty(), Modifier.weight(1f), Theme.textSecondary, style = Theme.data)
        if (filter.status == ReviewStatus.Pending && items.isNotEmpty()) {
            TextButton({ chosen = if (chosen == null) emptySet() else null }) {
                Text(if (chosen == null) "Select" else "Done", color = Theme.link, style = Theme.title)
            }
        }
    }
    chosen?.let { picked ->
        val ids = items.map { it.id }.filter { it in picked }
        BulkBar(
            ids.size, ids.size == items.size,
            onAll = { chosen = if (ids.size == items.size) emptySet() else items.map { it.id }.toSet() },
            onApprove = {
                session.decide("Couldn't approve them.") {
                    session.show(api.decideFlagged(ids, "approve").message("approved"))
                }
            },
            onReject = {
                confirmation = Confirmation(
                    "Reject ${ids.size} item${if (ids.size == 1) "" else "s"}?",
                    "Rejecting removes the selected clips and comments from clpr.",
                    "Reject and remove", "Couldn't reject them.",
                ) { session.show(api.decideFlagged(ids, "reject").message("rejected and removed")) }
            },
        )
    }
    PagedList(
        model.list,
        ListCopy("items", "Nothing here", "No ${filter.status.name.lowercase()} items in the queue."),
    ) { _, item ->
        val picked = chosen
        if (picked != null) {
            val isChosen = item.id in picked
            Row(
                Modifier.fillMaxWidth()
                    .toggleable(isChosen, role = Role.Checkbox) { chosen = if (it) picked + item.id else picked - item.id }
                    .padding(16.dp),
                Arrangement.spacedBy(12.dp),
            ) {
                Checkbox(isChosen, onCheckedChange = null)
                Facts(item)
            }
        } else {
            Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                Facts(item)
                // Every item has the same buttons, so screen readers need to hear which one they are on.
                fun named(button: String) = Modifier.semantics {
                    contentDescription = "$button: ${item.contentExcerpt ?: item.contentId}"
                }
                val commentsOf = item.commentClipId
                if (commentsOf != null) {
                    SecondaryButton("Open comments", named("Open comments")) { nav.open(CommentsRoute(commentsOf)) }
                } else if (item.contentType == "clip") {
                    SecondaryButton("Open clip", named("Open clip")) { nav.open(ClipRoute(item.contentId)) }
                }
                if (filter.status == ReviewStatus.Pending) {
                    PrimaryButton("Approve", named("Approve")) {
                        session.decide("Couldn't approve it.") {
                            api.approveFlagged(item.id)
                            session.show("Approved.")
                        }
                    }
                    SecondaryButton("Reject", named("Reject")) { rejecting = item }
                }
            }
        }
    }
    rejecting?.let { item -> RejectDialog(item) { rejecting = null } }
    Confirm(confirmation) { confirmation = null }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun BulkBar(count: Int, isAll: Boolean, onAll: () -> Unit, onApprove: () -> Unit, onReject: () -> Unit) {
    FlowRow(
        Modifier.fillMaxWidth().background(Theme.surface).padding(16.dp, 8.dp), Arrangement.spacedBy(8.dp),
    ) {
        TextButton(onAll) { Text(if (isAll) "Clear all" else "Select all", color = Theme.link, style = Theme.title) }
        TextButton(onApprove, enabled = count > 0) {
            Text("Approve $count", color = if (count > 0) Theme.link else Theme.textSecondary, style = Theme.title)
        }
        TextButton(onReject, enabled = count > 0) {
            Text("Reject $count", color = if (count > 0) Theme.warning else Theme.textSecondary, style = Theme.title)
        }
    }
}

@Composable
private fun Facts(item: FlaggedItem) {
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(4.dp)) {
        Text(item.badges, color = if (item.priority >= 50) Theme.warning else Theme.textTertiary, style = Theme.data)
        Text("Reason: ${item.reason}", color = Theme.textPrimary, style = Theme.body)
        Text(
            item.contentExcerpt?.let { "“$it”" } ?: "Content ${item.contentId}",
            color = Theme.textSecondary, style = Theme.body,
        )
        Text(
            listOfNotNull(item.contentAuthor?.let { "Posted by $it" }, dateAndTime(item.createdAt)).joinToString(" · "),
            color = Theme.textTertiary, style = Theme.data,
        )
    }
}

@Composable
private fun RejectDialog(item: FlaggedItem, onDismiss: () -> Unit) {
    val session = LocalSession.current
    var reason by remember { mutableStateOf("") }
    FormDialog(
        "Reject ${item.contentType}", "Reject", "Couldn't reject it.", isComplete = true, onDismiss,
        onSave = {
            session.api.rejectFlagged(item.id, reason.trim())
            session.show(if (item.removesContent) "Rejected and removed." else "Rejected.")
            session.moderationVersion++
        },
        explain = session::staleMessage,
    ) {
        FormField("Reason (optional)", reason, { reason = it }, limit = 1000, isLong = true)
        Text(
            if (item.removesContent) {
                "Rejecting removes this ${item.contentType} from clpr."
            } else {
                "Rejecting closes this flag. It doesn't remove anything."
            },
            color = Theme.textSecondary, style = Theme.body,
        )
    }
}
