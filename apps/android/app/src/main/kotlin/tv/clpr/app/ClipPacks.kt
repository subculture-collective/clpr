package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale
import kotlin.time.Instant
import kotlin.time.toJavaInstant
import kotlinx.serialization.Serializable

/** A week's most viewed clips of one channel, made into vertical videos to post elsewhere. */
@Serializable
data class ClipPack(
    val id: String,
    /** A calendar day, like "2026-11-16". */
    val weekStart: String,
    val status: String,
    val bytes: Long? = null,
    val clipCount: Int? = null,
    val expiresAt: Instant? = null,
    /** Signed, and only while the pack can be downloaded. */
    val downloadUrl: String? = null,
    val withdrawn: Boolean = false,
) {
    val week get() = "Week of ${countdownDay(weekStart, FormatStyle.MEDIUM)}"
    val download get() = downloadUrl.takeIf { status == "ready" && !withdrawn }

    val detail: String
        get() {
            if (withdrawn && status == "ready") {
                return "No longer available: a clip in it was removed, or you stopped featuring your clips"
            }
            return when (status) {
                "ready" -> listOfNotNull(
                    clipCount?.let { count(it, "clip") },
                    bytes?.let { it / 1e6 }?.let { String.format(Locale.getDefault(), if (it < 10) "%.1f MB" else "%.0f MB", it) },
                    expiresAt?.let { "available until ${monthAndDay(it)}" },
                ).joinToString(" · ")
                "pending", "building" -> "Being made…"
                "expired" -> "Expired after 7 days"
                else -> "Could not be made: none of the clips could be downloaded"
            }
        }
}

/** "Nov 16" */
fun monthAndDay(instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String =
    DateTimeFormatter.ofPattern("MMM d").withZone(zone).format(instant.toJavaInstant())

suspend fun ApiClient.clipPacks(): List<ClipPack> = get<ListEnvelope<ClipPack>>("users/me/clip-packs").data.orEmpty()

@Composable
fun ClipPacks(api: ApiClient) {
    val model = viewModel(key = "clip packs") { LoadedModel { api.clipPacks() } }
    Loaded(model, "clip packs") { packs ->
        LazyColumn {
            item {
                Note(
                    "Every Monday, your most-viewed clips of the past week as captioned vertical videos and a " +
                        "highlight reel, ready to post. Each pack is kept for 7 days.",
                    Modifier.padding(16.dp),
                )
            }
            if (packs.isEmpty()) {
                item { Note("No clip packs yet. They're made once you feature your clips.", Modifier.padding(16.dp)) }
            }
            items(packs, key = ClipPack::id) { PackRow(it) }
        }
    }
}

@Composable
private fun PackRow(pack: ClipPack) {
    val uriHandler = LocalUriHandler.current
    Column {
        HorizontalDivider(color = Theme.border)
        Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
            Column(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
                Text(pack.week, color = Theme.textPrimary, style = Theme.title)
                Note(pack.detail)
            }
            pack.download?.let { url ->
                SecondaryButton("Download", Modifier.semantics { contentDescription = "Download, ${pack.week}" }) {
                    uriHandler.openUri(url)
                }
            }
        }
    }
}
