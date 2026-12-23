package tv.clpr.app

import androidx.annotation.Keep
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
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.time.Clock
import kotlin.time.Instant
import kotlin.time.toJavaInstant
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Keep
@Serializable
enum class ExclusionReason(val wire: String, val title: String) {
    @SerialName("request") Request("request", "Request"),
    @SerialName("dmca") Dmca("dmca", "DMCA"),
    @SerialName("takedown") Takedown("takedown", "Takedown"),
}

private fun date(time: Instant) =
    DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withZone(ZoneId.systemDefault()).format(time.toJavaInstant())

private fun by(source: String) = if (source == "self_service") "by the broadcaster" else "by an admin"

/** A creator or one clip that countdowns leave out. */
@Serializable
class CountdownExclusion(
    val id: String,
    val broadcasterId: String?,
    val clipId: String?,
    val reason: ExclusionReason,
    val source: String,
    val note: String?,
    val createdAt: Instant,
) {
    val title get() = broadcasterId?.let { "Broadcaster $it" } ?: "Clip ${clipId.orEmpty()}"
    val detail
        get() = listOfNotNull(reason.title, by(source), date(createdAt), note?.takeIf { it.isNotEmpty() })
            .joinToString(" · ")
}

/** An uploaded video that still shows an excluded clip. */
@Serializable
class CountdownRemoval(
    val renderId: String,
    val kind: String,
    val youtubeVideoId: String,
    val editionDate: String,
    val seriesSlug: String,
    val clipId: String,
    val clipTitle: String,
    val broadcasterName: String,
    val exclusionReason: ExclusionReason,
    val exclusionSource: String,
    val excludedAt: Instant,
    val dueAt: Instant,
) {
    val studio get() = "https://studio.youtube.com/video/$youtubeVideoId/edit"
    val due get() = "${if (dueAt < Clock.System.now()) "Overdue since" else "Due"} ${date(dueAt)}"
    val detail
        get() = "In the ${if (kind == "short") "Short" else "countdown"} of $seriesSlug, $editionDate. " +
            "Excluded (${exclusionReason.title}, ${by(exclusionSource)}) on ${date(excludedAt)}."
}

private enum class Resolution(val wire: String, val title: String) {
    Edited("edited", "Clip cut from the video"),
    Removed("removed", "Video removed"),
    Kept("kept", "Kept (note why)"),
}

suspend fun ApiClient.countdownRemovals(): List<CountdownRemoval> =
    get<Envelope<List<CountdownRemoval>?>>("admin/countdowns/removals").data.orEmpty()

suspend fun ApiClient.countdownExclusions(): List<CountdownExclusion> =
    get<Envelope<List<CountdownExclusion>?>>("admin/countdowns/exclusions").data.orEmpty()

private class Countdowns(val removals: List<CountdownRemoval>, val exclusions: List<CountdownExclusion>)

private suspend fun ApiClient.countdowns() = coroutineScope {
    val removals = async { countdownRemovals() }
    val exclusions = async { countdownExclusions() }
    Countdowns(removals.await(), exclusions.await())
}

@Composable
fun CountdownsAdminScreen(nav: Navigator) {
    val api = nav.api
    val session = LocalSession.current
    var isExcluding by rememberSaveable { mutableStateOf(false) }
    var resolving by remember { mutableStateOf<CountdownRemoval?>(null) }
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    Screen("Countdowns", nav::back, actions = {
        ActionButton("Exclude", R.drawable.ic_add) { isExcluding = true }
    }) { modifier ->
        val model = viewModel { LoadedModel { api.countdowns() } }
        ReloadAfterDecisions { model.reload() }
        Loaded(model, "countdown controls", modifier) { found ->
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    "Broadcasters and clips left out of countdowns, and the uploaded videos that still show them.",
                    color = Theme.textSecondary, style = Theme.body,
                )
                FormHeading("Videos to fix")
                if (found.removals.isEmpty()) {
                    Text("No uploaded video shows an excluded clip.", color = Theme.textSecondary, style = Theme.body)
                }
                found.removals.forEach { RemovalRow(it) { resolving = it } }
                FormHeading("Left out")
                if (found.exclusions.isEmpty()) {
                    Text("Nothing is excluded.", color = Theme.textSecondary, style = Theme.body)
                }
                found.exclusions.forEach { exclusion ->
                    ExclusionRow(exclusion, onOpen = { nav.open(ClipRoute(it)) }) {
                        confirmation = Confirmation(
                            "Lift this exclusion?", "${exclusion.title} can appear in countdowns again.",
                            "Lift", "Couldn't lift the exclusion.",
                        ) {
                            api.text(Method.DELETE, "admin/countdowns/exclusions/${exclusion.id}")
                            session.show("Exclusion lifted.")
                        }
                    }
                }
            }
        }
    }
    if (isExcluding) ExclusionForm(api) { isExcluding = false }
    resolving?.let { ResolutionForm(it) { resolving = null } }
    Confirm(confirmation) { confirmation = null }
}

@Composable
private fun RemovalRow(removal: CountdownRemoval, onDone: () -> Unit) {
    val uriHandler = LocalUriHandler.current
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp), Arrangement.spacedBy(8.dp)) {
        Column(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
            Text("${removal.clipTitle} · ${removal.broadcasterName}", color = Theme.textPrimary, style = Theme.title)
            Text(removal.due, color = Theme.textTertiary, style = Theme.data)
            Text(removal.detail, color = Theme.textSecondary, style = Theme.body)
        }
        SecondaryButton(
            "Open in YouTube Studio",
            Modifier.semantics { contentDescription = "Open ${removal.clipTitle} in YouTube Studio" },
        ) { uriHandler.openUri(removal.studio) }
        PrimaryButton(
            "Mark done", Modifier.semantics { contentDescription = "Mark ${removal.clipTitle} done" }, onClick = onDone,
        )
    }
}

@Composable
private fun ExclusionRow(exclusion: CountdownExclusion, onOpen: (String) -> Unit, onLift: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(bottom = 8.dp), Arrangement.spacedBy(8.dp)) {
        Column(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
            Text(exclusion.title, color = Theme.textPrimary, style = Theme.title)
            Text(exclusion.detail, color = Theme.textSecondary, style = Theme.body)
        }
        exclusion.clipId?.let {
            SecondaryButton("Open clip", Modifier.semantics { contentDescription = "Open ${exclusion.title}" }) { onOpen(it) }
        }
        SecondaryButton("Lift", Modifier.semantics { contentDescription = "Lift ${exclusion.title}" }, onClick = onLift)
    }
}

private enum class Target(val title: String) { Broadcaster("Broadcaster"), Clip("One clip") }

@Composable
private fun ExclusionForm(api: ApiClient, onDismiss: () -> Unit) {
    val session = LocalSession.current
    var target by rememberSaveable { mutableStateOf(Target.Broadcaster) }
    var broadcaster by rememberSaveable { mutableStateOf("") }
    var clip by remember { mutableStateOf<Clip?>(null) }
    var reason by rememberSaveable { mutableStateOf(ExclusionReason.Request) }
    var note by rememberSaveable { mutableStateOf("") }
    var isChoosing by rememberSaveable { mutableStateOf(false) }
    FormDialog(
        "Leave out", "Exclude", "Couldn't exclude it.",
        isComplete = if (target == Target.Clip) clip != null else broadcaster.isNotBlank(), onDismiss,
        onSave = {
            api.text(
                Method.POST, "admin/countdowns/exclusions",
                buildJsonObject {
                    put("reason", reason.wire)
                    if (target == Target.Clip) put("clip_id", clip?.id) else put("broadcaster_id", broadcaster.trim())
                    if (note.isNotBlank()) put("note", note.trim())
                },
            )
            session.show("Excluded from countdowns.")
            session.moderationVersion++
        },
        explain = { it.complaint },
    ) {
        ChoiceRow("What", Target.entries, target, Target::title) { target = it }
        if (target == Target.Broadcaster) {
            FormField("Twitch broadcaster ID", broadcaster, { broadcaster = it }, limit = 50)
        } else {
            SecondaryButton(if (clip == null) "Choose clip" else "Change clip") { isChoosing = true }
            clip?.let { Text(it.title, color = Theme.textPrimary, style = Theme.body) }
        }
        ChoiceRow("Reason", ExclusionReason.entries, reason, ExclusionReason::title) { reason = it }
        FormField("Note (optional)", note, { note = it }, limit = 500, isLong = true)
        if (isChoosing) ClipPicker("Choose clip", api, { isChoosing = false }) { clip = it }
    }
}

@Composable
private fun ResolutionForm(removal: CountdownRemoval, onDismiss: () -> Unit) {
    val session = LocalSession.current
    var resolution by rememberSaveable { mutableStateOf(Resolution.Edited) }
    var note by rememberSaveable { mutableStateOf("") }
    FormDialog(
        "Mark done", "Done", "Couldn't mark it done.",
        isComplete = resolution != Resolution.Kept || note.isNotBlank(), onDismiss,
        onSave = {
            session.api.text(
                Method.POST, "admin/countdowns/removals",
                buildJsonObject {
                    put("render_id", removal.renderId)
                    put("clip_id", removal.clipId)
                    put("resolution", resolution.wire)
                    if (note.isNotBlank()) put("note", note.trim())
                },
            )
            session.show("Marked done.")
            session.moderationVersion++
        },
        explain = { session.staleMessage(it) ?: it.complaint },
    ) {
        Text(removal.clipTitle, color = Theme.textPrimary, style = Theme.title)
        ChoiceRow("What happened", Resolution.entries, resolution, Resolution::title) { resolution = it }
        FormField("Note", note, { note = it }, limit = 500, isLong = true)
        Text("It leaves this list for good.", color = Theme.textSecondary, style = Theme.body)
    }
}
