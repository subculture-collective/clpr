package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
data class PendingSubmission(
    val id: String,
    val twitchClipId: String,
    /** The clip's page where it came from. Empty for a video that was uploaded to clpr. */
    val twitchClipUrl: String,
    val title: String? = null,
    val customTitle: String? = null,
    val broadcasterNameOverride: String? = null,
    val broadcasterName: String? = null,
    val creatorName: String? = null,
    val gameName: String? = null,
    val tags: List<String>? = null,
    val isNsfw: Boolean,
    val submissionReason: String? = null,
    val thumbnailUrl: String? = null,
    val duration: Double? = null,
    val viewCount: Int,
    val createdAt: Instant,
    val user: Submitter? = null,
    val sourceType: String? = null,
    val sourcePlatform: String? = null,
) {
    @Serializable
    data class Submitter(
        val username: String, val displayName: String? = null, val karmaPoints: Int? = null, val role: String? = null,
    )

    val shownTitle get() = listOfNotNull(customTitle, title).firstOrNull(String::isNotEmpty) ?: "Untitled"
    val submitter get() = user?.run { displayName ?: username } ?: "Unknown"

    /** What the player needs to show it before it is a clip. */
    val clip
        get() = Clip(
            id = id, twitchClipId = twitchClipId, twitchClipUrl = twitchClipUrl, title = shownTitle,
            creatorName = creatorName.orEmpty(), broadcasterName = broadcasterNameOverride ?: broadcasterName.orEmpty(),
            broadcasterId = null, gameName = gameName, gameId = null, thumbnailUrl = thumbnailUrl,
            duration = duration, viewCount = viewCount, createdAt = createdAt, isNsfw = isNsfw, transcriptSnippet = null,
            sourceType = sourceType, sourcePlatform = sourcePlatform,
        )
}

/** Submissions that are waiting for a decision. */
suspend fun ApiClient.pendingSubmissions(page: Int, limit: Int = 20): AdminList<PendingSubmission> =
    get("admin/submissions", "page" to "$page", "limit" to "$limit")

suspend fun ApiClient.approveSubmission(id: String) {
    text(Method.POST, "admin/submissions/$id/approve")
}

suspend fun ApiClient.rejectSubmission(id: String, reason: String) {
    text(Method.POST, "admin/submissions/$id/reject", buildJsonObject { put("reason", reason) })
}

@Composable
fun PendingSubmissionsScreen(nav: Navigator) = Screen("Submissions", nav::back) { modifier ->
    val api = nav.api
    val model = viewModel { PagedListModel(PendingSubmission::id) { page: Int? -> api.pendingSubmissions(page ?: 1).page() } }
    ReloadAfterDecisions(model::reload)
    PagedList(model, ListCopy("submissions", "No pending submissions", "All caught up."), modifier) { _, submission ->
        LinkRow(
            submission.shownTitle,
            "Submitted by ${submission.submitter} · ${dateAndTime(submission.createdAt)}",
            image = RowImage(submission.thumbnailUrl.takeUnless { submission.isNsfw }),
        ) { nav.openSubmission(submission) }
    }
}

/** One submission: play it, then decide. */
@Composable
fun PendingSubmissionScreen(submission: PendingSubmission, nav: Navigator) {
    val session = LocalSession.current
    var isPlaying by remember { mutableStateOf(false) }
    var isRejecting by rememberSaveable { mutableStateOf(false) }
    var isApproving by remember { mutableStateOf(false) }
    val clip = remember(submission) { submission.clip }
    StageScreen("Submission", hidesBar = true, nav::back) { isLandscape ->
        ClipStage(clip, isLandscape, isPlaying, { isPlaying = it }, nav::back, recordsHistory = false) {
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp),
            ) {
                Text(submission.shownTitle, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                PrimaryButton("Approve", isWorking = isApproving) {
                    val close = nav.closer()
                    session.decide("Couldn't approve it.") {
                        isApproving = true
                        try {
                            session.api.approveSubmission(submission.id)
                        } finally {
                            isApproving = false
                        }
                        session.show("Approved.")
                        close()
                    }
                }
                SecondaryButton("Reject", enabled = !isApproving) { isRejecting = true }
                if (submission.isNsfw) FactRow("Rating", "Mature content")
                submission.submissionReason?.takeIf(String::isNotEmpty)?.let { FactRow("Why they sent it", it) }
                FactRow(
                    "Submitted by",
                    listOfNotNull(
                        submission.submitter,
                        submission.user?.karmaPoints?.let { "$it karma" },
                        submission.user?.role?.takeIf { it != "user" },
                    ).joinToString(" · "),
                )
                submission.broadcasterName?.let { FactRow("Broadcaster", it) }
                submission.broadcasterNameOverride?.let { FactRow("Broadcaster, as submitted", it) }
                submission.creatorName?.let { FactRow("Clipped by", it) }
                submission.gameName?.let { FactRow("Twitch category", it) }
                submission.tags?.takeIf { it.isNotEmpty() }?.let { FactRow("Tags", it.joinToString()) }
                if (clip.origin == "Twitch") FactRow("Twitch views", "${submission.viewCount}")
                FactRow("Submitted", dateAndTime(submission.createdAt))
                clip.origin?.let { WebButton("View on $it", submission.twitchClipUrl) }
            }
        }
    }
    if (isRejecting) RejectSubmissionDialog(submission, { isRejecting = false }, nav::back)
}

@Composable
private fun RejectSubmissionDialog(submission: PendingSubmission, onDismiss: () -> Unit, onDone: () -> Unit) {
    val session = LocalSession.current
    var reason by rememberSaveable { mutableStateOf("") }
    FormDialog(
        "Reject submission", "Reject", "Couldn't reject it.", reason.trim().length >= 3, onDismiss,
        onSave = {
            session.api.rejectSubmission(submission.id, reason.trim())
            session.show("Rejected.")
            session.moderationVersion++
            onDone()
        },
        explain = session::staleMessage,
    ) {
        FormField("Reason", reason, { reason = it }, limit = 1000, isLong = true)
        Text("${submission.submitter} will see this reason.", color = Theme.textSecondary, style = Theme.body)
    }
}
