package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
data class Report(
    val id: String,
    val reportableType: String,
    val reportableId: String,
    val reason: String,
    val description: String? = null,
    val status: String,
    val createdAt: Instant,
    val reporterUsername: String? = null,
    /** Null once it no longer exists. */
    val subject: Subject? = null,
) {
    /** What was reported, as it is now. */
    @Serializable
    data class Subject(
        /** Who wrote the comment, or the person reported. */
        val userId: String? = null,
        val username: String? = null,
        /** The clip reported, or the one commented on. */
        val clipId: String? = null,
        val clipTitle: String? = null,
        val comment: String? = null,
        val isRemoved: Boolean,
    )

    val reasonTitle
        get() = ReportReason.entries.firstOrNull { it.name.lowercase() == reason }?.title
            ?: reason.replaceFirstChar(Char::uppercase)

    val aboutTitle get() = "Reported ${if (reportableType == "user") "person" else reportableType}"

    /** The comment, the clip's title or the person's name. */
    val about
        get() = when {
            subject == null -> "This $reportableType no longer exists."
            reportableType == "comment" ->
                if (subject.isRemoved) "This comment was already removed." else subject.comment.orEmpty()
            reportableType == "clip" ->
                subject.clipTitle.orEmpty() + if (subject.isRemoved) " (already removed)" else ""
            else -> subject.username.orEmpty()
        }
}

@Serializable
class ReportDetail(val report: Report, val relatedReports: List<Report>? = null)

enum class ReportStatus { All, Pending, Reviewed, Actioned, Dismissed }

enum class ReportedType { All, Clip, Comment, User }

suspend fun ApiClient.reports(status: String?, type: String?, page: Int, limit: Int = 20): AdminList<Report> {
    val query = listOfNotNull(
        "page" to "$page", "limit" to "$limit", status?.let { "status" to it }, type?.let { "type" to it },
    )
    return get("admin/reports", *query.toTypedArray())
}

/** [action] is "mark_false", "remove_content" or "ban_user". */
suspend fun ApiClient.resolveReport(id: String, action: String) {
    text(
        Method.PUT, "admin/reports/$id",
        buildJsonObject {
            put("status", if (action == "mark_false") "dismissed" else "actioned")
            put("action", action)
        },
    )
}

private data class ReportFilter(val status: ReportStatus = ReportStatus.Pending, val type: ReportedType = ReportedType.All)

@Composable
fun ReportsScreen(nav: Navigator) = Screen("Reports", nav::back) { modifier ->
    val api = nav.api
    val model = viewModel {
        ChoiceListModel(ReportFilter(), Report::id) { filter: ReportFilter, page: Int? ->
            api.reports(
                filter.status.takeIf { it != ReportStatus.All }?.name?.lowercase(),
                filter.type.takeIf { it != ReportedType.All }?.name?.lowercase(),
                page ?: 1,
            ).page()
        }
    }
    ReloadAfterDecisions(model.list::reload)
    val filter = model.choice
    Column(modifier.background(Theme.background)) {
        Column(Modifier.padding(horizontal = 16.dp)) {
            ChoiceRow("Status", ReportStatus.entries, filter.status, { it.name }) { model.choose(filter.copy(status = it)) }
            ChoiceRow("Type", ReportedType.entries, filter.type, { it.name }) { model.choose(filter.copy(type = it)) }
        }
        PagedList(model.list, ListCopy("reports", "No reports", "Nothing matches these filters.")) { _, report ->
            val summary = listOf(
                report.reportableType.replaceFirstChar(Char::uppercase),
                report.status.replaceFirstChar(Char::uppercase),
                dateAndTime(report.createdAt),
            ).joinToString(" · ")
            LinkRow(
                report.reasonTitle, listOfNotNull(summary, report.description).joinToString("\n"),
                note = "${report.aboutTitle}: ${report.about}",
            ) {
                nav.open(ReportRoute(report.id))
            }
        }
    }
}

/** One report: what it is about, who sent it and what to do. */
@Composable
fun ReportScreen(id: String, nav: Navigator) = Screen("Report", nav::back) { modifier ->
    val api = nav.api
    val session = LocalSession.current
    val model = viewModel { LoadedModel { api.get<ReportDetail>("admin/reports/$id") } }
    ReloadAfterDecisions { model.reload(isQuiet = true) }
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }

    fun ask(title: String, message: String, button: String, action: String, done: String) {
        confirmation = Confirmation(title, message, button, "Couldn't update the report.") {
            session.api.resolveReport(id, action)
            session.show(done)
        }
    }

    Loaded(model, "reports", modifier) { detail ->
        val report = detail.report
        val subject = report.subject
        val isComment = report.reportableType == "comment"
        val others = detail.relatedReports.orEmpty().filter { it.id != report.id }
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp),
        ) {
            FactRow("Reason", report.reasonTitle)
            report.description?.let { FactRow("Details", it) }
            FactRow(report.aboutTitle, report.about)
            if (isComment) {
                subject?.username?.let { FactRow("Written by", it) }
                subject?.clipTitle?.let { FactRow("On the clip", it) }
            }
            report.reporterUsername?.let { FactRow("Reported by", it) }
            FactRow("When", dateAndTime(report.createdAt))
            FactRow("Status", report.status.replaceFirstChar(Char::uppercase))
            if (others.isNotEmpty()) FactRow("Other reports about this", others.joinToString { it.reasonTitle })
            subject?.clipId?.let { clip ->
                if (isComment) {
                    SecondaryButton("Open comments") { nav.open(CommentsRoute(clip)) }
                } else if (!subject.isRemoved) {
                    SecondaryButton("Open clip") { nav.open(ClipRoute(clip)) }
                }
            }
            subject?.userId?.let { person -> SecondaryButton("Open person") { nav.open(FoundPersonRoute(person)) } }
            if (report.status == "pending") {
                if (report.reportableType != "user") {
                    SecondaryButton("Remove content") {
                        ask(
                            "Remove this ${report.reportableType}?",
                            "This will remove the reported content and mark the report as actioned.",
                            "Remove content", "remove_content", "Removed.",
                        )
                    }
                }
                if (report.reportableType != "clip") {
                    SecondaryButton("Ban user") {
                        ask(
                            "Ban this user?", "This will ban the user who created the reported content.",
                            "Ban user", "ban_user", "Banned.",
                        )
                    }
                }
                SecondaryButton("Dismiss") {
                    ask(
                        "Dismiss this report?", "This will mark the report as dismissed (false report).",
                        "Dismiss", "mark_false", "Report dismissed.",
                    )
                }
            }
        }
    }
    Confirm(confirmation) { confirmation = null }
}
