package tv.clpr.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.DateFormat
import java.text.NumberFormat
import java.util.Date
import kotlin.time.Instant

@Composable
fun SubmissionsScreen(api: ApiClient, onBack: () -> Unit, onOpenClip: (id: String) -> Unit) =
    Screen("My submissions", onBack) { modifier ->
        if (!LocalSession.current.isSignedIn) {
            SignInInvitation("Sign in to see the clips you have submitted.", "see your submissions", modifier)
            return@Screen
        }
        PagedList(
            viewModel { PagedListModel(SubmissionEntry::id) { page: Int? -> api.submissions(page ?: 1) } },
            ListCopy("submissions", "No submissions yet", "Clips you submit appear here, with what became of them."),
            modifier,
        ) { _, entry ->
            when (entry) {
                is SubmissionEntry.Totals -> Totals(entry.stats)
                is SubmissionEntry.Sent -> SubmissionRow(entry.submission, onOpenClip)
            }
        }
    }

/** The rows of the You tab for submitting. */
@Composable
fun SubmissionRows(onOpen: (route: Any) -> Unit) {
    LinkRow("Submit a clip", "From Twitch, another site or your videos.") { onOpen(SubmitRoute()) }
    HorizontalDivider(color = Theme.border)
    LinkRow("My submissions", "See what became of the clips you sent.") { onOpen(SubmissionsRoute) }
}

@Composable
private fun Totals(stats: SubmissionStats) {
    val rate = NumberFormat.getPercentInstance().apply { maximumFractionDigits = 1 }.format(stats.approvalRate / 100)
    Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
        Total("Submitted", "${stats.totalSubmissions}")
        Total("Approved", "${stats.approvedCount}")
        Total("Waiting for review", "${stats.pendingCount}")
        Total("Approval rate", rate)
    }
}

@Composable
private fun Total(name: String, value: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
        Text(name, Modifier.weight(1f), Theme.textSecondary, style = Theme.body)
        Text(value, color = Theme.textPrimary, style = Theme.title)
    }
}

/** The last five sent, under the form, with the way to the rest. */
@Composable
fun RecentSubmissions(api: ApiClient, onOpenAll: () -> Unit) {
    var recent by remember { mutableStateOf(emptyList<Submission>()) }
    // The form works without them.
    LaunchedEffect(Unit) {
        try {
            recent = api.recentSubmissions()
        } catch (_: ApiError) {
        }
    }
    if (recent.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        HorizontalDivider(color = Theme.border)
        Text("Your recent submissions", Modifier.semantics { heading() }, Theme.textSecondary, style = Theme.title)
        recent.forEach { submission ->
            Column(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
                Text(submission.name, color = Theme.textPrimary, style = Theme.body)
                Text("${submission.statusText} · ${submission.createdAt.date}", color = Theme.textSecondary, style = Theme.data)
            }
        }
        SecondaryButton("My submissions", onClick = onOpenAll)
    }
}

@Composable
private fun SubmissionRow(submission: Submission, onOpenClip: (String) -> Unit) {
    val clipId = submission.clipId?.takeIf { submission.status == "approved" }
    val open = if (clipId == null) Modifier else Modifier.clickable { onOpenClip(clipId) }
    Column(
        Modifier.fillMaxWidth().then(open).padding(16.dp).semantics(mergeDescendants = true) {},
        Arrangement.spacedBy(4.dp),
    ) {
        submission.thumbnailUrl?.ifBlank { null }?.let { Picture(it) }
        Text(submission.name, color = Theme.textPrimary, style = Theme.title)
        Text(
            submission.statusText,
            color = if (submission.status == "rejected") Theme.warning else Theme.link, style = Theme.body,
        )
        submission.rejectionReason?.ifBlank { null }?.let {
            Text("Reason: $it", color = Theme.textPrimary, style = Theme.body)
        }
        val about = listOfNotNull(submission.broadcasterName?.ifBlank { null }, submission.gameName?.ifBlank { null })
        if (about.isNotEmpty()) Text(about.joinToString(" · "), color = Theme.textSecondary, style = Theme.body)
        submission.tags?.takeIf { it.isNotEmpty() }?.let {
            Text(it.joinToString(), color = Theme.textSecondary, style = Theme.body)
        }
        Text("Submitted ${submission.createdAt.date}", color = Theme.textTertiary, style = Theme.data)
        submission.reviewedAt?.let { Text("Reviewed ${it.date}", color = Theme.textTertiary, style = Theme.data) }
    }
}

private val Instant.date: String
    get() = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(toEpochMilliseconds()))
