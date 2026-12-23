package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Instant
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement

/** A webhook delivery that was given up on. */
@Serializable
class WebhookFailure(
    val id: String,
    val eventType: String,
    val payload: String,
    val errorMessage: String,
    val httpStatusCode: Int?,
    val attemptCount: Int,
    val movedToDlqAt: Instant,
    val replayedAt: Instant?,
    val replaySuccessful: Boolean?,
) {
    val state
        get() = when {
            replayedAt == null -> "Pending"
            replaySuccessful == true -> "Replayed"
            else -> "Replay failed"
        }

    /** Indented when it's JSON. */
    val readablePayload
        get() = try {
            indented.encodeToString(JsonElement.serializer(), indented.parseToJsonElement(payload))
        } catch (_: SerializationException) {
            payload
        }
}

@OptIn(ExperimentalSerializationApi::class)
private val indented = Json { prettyPrint = true; prettyPrintIndent = "  " }

@Serializable
private class WebhookPage(val items: List<WebhookFailure>?, val pagination: Pagination) {
    @Serializable
    class Pagination(val page: Int, val total: Int, val totalPages: Int)
}

suspend fun ApiClient.webhookFailures(page: Int): Page<WebhookFailure, Int> {
    val found = get<WebhookPage>("admin/webhooks/dlq", "page" to "$page", "limit" to "20")
    return Page(found.items.orEmpty(), if (found.pagination.page < found.pagination.totalPages) page + 1 else null)
}

suspend fun ApiClient.webhookFailureCount(): Int =
    get<WebhookPage>("admin/webhooks/dlq", "page" to "1", "limit" to "1").pagination.total

@Composable
fun WebhookFailuresScreen(api: ApiClient, onBack: () -> Unit) {
    val session = LocalSession.current
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    var shown by remember { mutableStateOf<WebhookFailure?>(null) }
    Screen("Webhook failures", onBack) { modifier ->
        val model = viewModel { PagedListModel(WebhookFailure::id) { page: Int? -> api.webhookFailures(page ?: 1) } }
        ReloadAfterDecisions(model::reload)
        PagedList(
            model,
            ListCopy("webhook failures", "No failed deliveries", "All webhook deliveries are being processed."),
            modifier,
        ) { _, failure ->
            FailureRow(
                failure,
                onShow = { shown = failure },
                onReplay = {
                    confirmation = Confirmation(
                        "Replay this delivery?", "The ${failure.eventType} event is sent to its subscriber again.",
                        "Replay", "The replay didn't go through.", isHarmful = false,
                    ) {
                        try {
                            api.text(Method.POST, "admin/webhooks/dlq/${failure.id}/replay")
                        } catch (error: ApiError) {
                            // The failure now says that a replay was tried.
                            session.moderationVersion++
                            throw error
                        }
                        session.show("Delivered.")
                    }
                },
                onDelete = {
                    confirmation = Confirmation(
                        "Delete this failure?",
                        "The ${failure.eventType} event can't be replayed after this. You can't undo it.",
                        "Delete", "Couldn't delete it.",
                    ) {
                        api.text(Method.DELETE, "admin/webhooks/dlq/${failure.id}")
                        session.show("Deleted.")
                    }
                },
            )
        }
    }
    shown?.let { failure ->
        Dialog({ shown = null }, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
            Screen(failure.eventType, { shown = null }) { modifier ->
                SelectionContainer(modifier.fillMaxSize().background(Theme.background)) {
                    Text(
                        failure.readablePayload, Modifier.verticalScroll(rememberScrollState()).padding(16.dp),
                        Theme.textPrimary, style = Theme.data,
                    )
                }
            }
        }
    }
    Confirm(confirmation) { confirmation = null }
}

@Composable
private fun FailureRow(failure: WebhookFailure, onShow: () -> Unit, onReplay: () -> Unit, onDelete: () -> Unit) {
    val detail = listOfNotNull(
        failure.state, count(failure.attemptCount, "attempt"), failure.httpStatusCode?.let { "HTTP $it" },
        dateAndTime(failure.movedToDlqAt),
    ).joinToString(" · ")
    fun spoken(action: String) = Modifier.semantics { contentDescription = "$action ${failure.eventType}" }
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
        Column(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
            Text(failure.eventType, color = Theme.textPrimary, style = Theme.title)
            Text(detail, color = Theme.textTertiary, style = Theme.data)
            Text(failure.errorMessage, color = Theme.textSecondary, style = Theme.body)
        }
        SecondaryButton("View payload", spoken("View payload of"), onClick = onShow)
        if (failure.replaySuccessful != true) PrimaryButton("Replay", spoken("Replay"), onClick = onReplay)
        SecondaryButton("Delete", spoken("Delete"), onClick = onDelete)
    }
}
