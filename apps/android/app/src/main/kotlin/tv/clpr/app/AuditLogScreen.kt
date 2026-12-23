package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Clock
import kotlin.time.Duration.Companion.days
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

@Serializable
data class AuditEntry(
    val id: String,
    val action: String,
    val entityType: String? = null,
    val actor: Person? = null,
    val target: Person? = null,
    val reason: String? = null,
    val createdAt: Instant,
) {
    @Serializable
    data class Person(val id: String? = null, val username: String? = null)

    val title get() = AuditAction.entries.firstOrNull { it.id == action }?.title ?: action.words()

    fun detail(time: String) = listOfNotNull(
        actor?.username?.takeIf(String::isNotEmpty)?.let { "By $it" },
        target?.username?.takeIf(String::isNotEmpty)?.let { "About $it" } ?: entityType?.words(),
        time,
    ).joinToString(" · ")

    private fun String.words() = split('_').joinToString(" ") { it.replaceFirstChar(Char::uppercase) }
}

/** The API's names, in the order and words of the website. */
enum class AuditAction(val id: String, val title: String) {
    All("", "All actions"),
    BanUser("ban_user", "User banned"),
    UnbanUser("unban_user", "User unbanned"),
    SuspendComments("suspend_comment_privileges", "Comment privileges suspended"),
    LiftCommentSuspension("lift_comment_suspension", "Comment suspension lifted"),
    EnableCommentReview("enable_comment_review", "Comment review turned on"),
    DisableCommentReview("disable_comment_review", "Comment review turned off"),
    UpdateRole("update_user_role", "User role changed"),
    UpdateKarma("update_user_karma", "User karma changed"),
    AwardBadge("award_badge", "Badge awarded"),
    RemoveBadge("remove_badge", "Badge removed"),
    Approve("approve", "Submission approved"),
    Reject("reject", "Submission rejected"),
    ResolveAppeal("resolve_appeal", "Appeal resolved"),
    AddModerator("add_moderator", "Channel moderator added"),
    RemoveModerator("remove_moderator", "Channel moderator removed"),
    UpdateModerator("update_moderator_permissions", "Channel moderator role changed"),
    ClipHidden("clip_hidden", "Clip hidden"),
    ClipUnhidden("clip_unhidden", "Clip unhidden"),
    ClipDetails("clip_metadata_updated", "Clip details updated"),
    DmcaReceived("dmca_notice_received", "DMCA notice received"),
    DmcaReviewed("dmca_notice_reviewed", "DMCA notice reviewed"),
    DmcaTakedown("dmca_takedown_processed", "DMCA takedown processed"),
    DmcaStrike("dmca_strike_issued", "DMCA strike issued"),
    DmcaSuspended("dmca_user_suspended", "DMCA user suspended"),
    DmcaTerminated("dmca_user_terminated", "DMCA user terminated"),
    DmcaCounterReceived("dmca_counter_notice_received", "DMCA counter-notice received"),
    DmcaCounterForwarded("dmca_counter_notice_forwarded", "DMCA counter-notice forwarded"),
    DmcaReinstated("dmca_content_reinstated", "DMCA content reinstated"),
    DmcaLawsuit("dmca_lawsuit_filed", "DMCA lawsuit filed"),
    DeletionRequested("account_deletion_requested", "Account deletion requested"),
    DeletionCancelled("account_deletion_cancelled", "Account deletion cancelled"),
}

enum class AuditPeriod(val days: Int?, val title: String) {
    Week(7, "Last 7 days"), Month(30, "Last 30 days"), Year(365, "Last year"), All(null, "All time")
}

/** This response is the only one the app reads that uses camelCase names. */
private val auditJson = Json { ignoreUnknownKeys = true }

@Serializable
private class AuditFound(val logs: List<AuditEntry>? = null, val total: Int, val limit: Int, val offset: Int)

/** The cursor is how many entries to skip. */
suspend fun ApiClient.auditLog(
    action: AuditAction, period: AuditPeriod, search: String, aboutId: String?, offset: Int,
): Page<AuditEntry, Int> {
    val query = listOfNotNull(
        "limit" to "50", "offset" to "$offset",
        if (action == AuditAction.All) null else "action" to action.id,
        period.days?.let { "startDate" to Instant.fromEpochSeconds((Clock.System.now() - it.days).epochSeconds).toString() },
        if (search.isEmpty()) null else "search" to search,
        aboutId?.let { "target" to it },
    )
    val body = text(Method.GET, "moderation/audit-logs", query = query.toTypedArray())
    val found = try {
        auditJson.decodeFromString<AuditFound>(body)
    } catch (_: SerializationException) {
        throw ApiError.InvalidResponse
    }
    val next = found.offset + found.limit
    return Page(found.logs.orEmpty(), if (next < found.total) next else null)
}

private data class AuditFilter(
    val action: AuditAction = AuditAction.All, val period: AuditPeriod = AuditPeriod.Month, val search: String = "",
)

@Composable
fun AuditLogScreen(route: AuditLogRoute, onBack: () -> Unit) = Screen("Audit logs", onBack) { modifier ->
    val api = LocalSession.current.api
    var text by rememberSaveable { mutableStateOf("") }
    val model = viewModel {
        ChoiceListModel(AuditFilter(), AuditEntry::id) { filter: AuditFilter, offset: Int? ->
            api.auditLog(filter.action, filter.period, filter.search, route.aboutId, offset ?: 0)
        }
    }
    val filter = model.choice
    Column(modifier.background(Theme.background)) {
        SearchBox("Search reasons", text, { text = it; if (it.isEmpty()) model.choose(model.choice.copy(search = "")) }) {
            model.choose(model.choice.copy(search = text.trim()))
        }
        Column(Modifier.padding(horizontal = 16.dp)) {
            route.aboutName?.let { Text("About $it", color = Theme.textSecondary, style = Theme.body) }
            ChoiceRow("Action", AuditAction.entries, filter.action, { it.title }) { model.choose(filter.copy(action = it)) }
            ChoiceRow("When", AuditPeriod.entries, filter.period, { it.title }) { model.choose(filter.copy(period = it)) }
        }
        PagedList(model.list, ListCopy("entries", "No entries", "Nothing matches these filters.")) { _, entry ->
            Column(
                Modifier.fillMaxWidth().padding(16.dp).semantics(mergeDescendants = true) {},
                Arrangement.spacedBy(4.dp),
            ) {
                Text(entry.title, color = Theme.textPrimary, style = Theme.title)
                entry.reason?.takeIf(String::isNotEmpty)?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
                Text(entry.detail(dateAndTime(entry.createdAt)), color = Theme.textTertiary, style = Theme.data)
            }
        }
    }
}
