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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Instant
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import okhttp3.RequestBody.Companion.toRequestBody

@Serializable
class SyncStatus(val status: String, val lastSyncAt: Instant?)

@Serializable
class SyncResult(
    val clipsFetched: Int,
    val clipsCreated: Int,
    val clipsUpdated: Int,
    val clipsSkipped: Int,
    /** The API sends null when there were none. */
    val errors: List<String>?,
    val durationMs: Long,
)

/** The server fetches from Twitch before it answers, which takes a while. */
suspend fun ApiClient.syncClips(): SyncResult = decode(upload("admin/sync/clips", "{}".toRequestBody()))

/** Whether the answer got lost on the way. The server finishes a sync that nobody waits for. */
val ApiError.lostTheAnswer
    get() = this is ApiError.Offline || this is ApiError.InvalidResponse ||
        this is ApiError.Server && (status in 502..504 || status in 520..524)

/** Outlives the screen's rotation, so a sync that is running is still shown as running. */
private class SyncModel(private val api: ApiClient) : ViewModel() {
    var isSyncing by mutableStateOf(false)
        private set
    var result by mutableStateOf<SyncResult?>(null)
        private set

    fun sync(session: Session, onDone: () -> Unit) {
        isSyncing = true
        viewModelScope.launch {
            try {
                result = api.syncClips()
                onDone()
            } catch (error: ApiError) {
                session.show(
                    if (error.lostTheAnswer) {
                        "Lost touch with the server. The sync may still be running, so check back in a few minutes."
                    } else {
                        "The sync didn't finish. ${error.advice}"
                    },
                    isProblem = true,
                )
            }
            isSyncing = false
        }
    }
}

@Composable
fun SyncScreen(onBack: () -> Unit) = Screen("Sync controls", onBack) { modifier ->
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { LoadedModel { api.get<SyncStatus>("admin/sync/status") } }
    val sync = viewModel { SyncModel(api) }
    var asksToSync by rememberSaveable { mutableStateOf(false) }
    Loaded(model, "sync controls", modifier) { status ->
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
            Arrangement.spacedBy(12.dp),
        ) {
            Text("Fetch trending clips from Twitch now.", color = Theme.textSecondary, style = Theme.body)
            FactRow("Status", if (status.status == "ready") "Ready" else "Never run")
            FactRow("Last sync", status.lastSyncAt?.let { dateAndTime(it) } ?: "Never")
            PrimaryButton(
                if (sync.isSyncing) "Syncing" else "Sync now", enabled = !sync.isSyncing,
            ) { asksToSync = true }
            sync.result?.let { Outcome(it) }
        }
    }
    if (asksToSync) {
        ConfirmDialog(
            "Sync clips now?",
            "This adds new clips from Twitch to clpr and updates the ones it has. It can take a few minutes.",
            "Sync", { asksToSync = false }, isHarmful = false,
        ) { sync.sync(session) { model.reload(isQuiet = true) } }
    }
}

@Composable
private fun Outcome(result: SyncResult) {
    FormHeading("Sync finished")
    FactRow("Fetched", result.clipsFetched.formatted)
    FactRow("Added", result.clipsCreated.formatted)
    FactRow("Updated", result.clipsUpdated.formatted)
    FactRow("Skipped", result.clipsSkipped.formatted)
    FactRow("Time taken", "${oneDecimal(result.durationMs / 1000.0)} seconds")
    result.errors?.takeIf { it.isNotEmpty() }?.let { FactRow("Errors", it.take(10).joinToString("\n")) }
}
