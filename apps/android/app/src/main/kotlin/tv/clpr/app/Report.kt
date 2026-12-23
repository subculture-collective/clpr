package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.launch
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Something a person can report. */
data class ReportTarget(val kind: Kind, val id: String) {
    enum class Kind { Clip, Comment, User }
}

enum class ReportReason(val title: String) {
    Spam("Spam"), Harassment("Harassment"), Nsfw("Mature content"), Violence("Violence"), Copyright("Copyright"),
    Other("Other")
}

suspend fun ApiClient.report(target: ReportTarget, reason: ReportReason, details: String) {
    text(
        Method.POST, "reports",
        buildJsonObject {
            put("reportable_type", target.kind.name.lowercase())
            put("reportable_id", target.id)
            put("reason", reason.name.lowercase())
            if (details.isNotEmpty()) put("description", details)
        },
    )
}

/** A full-screen form. Ask only when someone is signed in. */
@Composable
fun ReportDialog(target: ReportTarget, onDismiss: () -> Unit) {
    val session = LocalSession.current
    val scope = rememberCoroutineScope()
    var reason by rememberSaveable { mutableStateOf(ReportReason.Spam) }
    var details by rememberSaveable { mutableStateOf("") }
    var isSending by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }

    fun send() {
        isSending = true
        problem = null
        scope.launch {
            try {
                session.api.report(target, reason, details.trim())
                onDismiss()
                session.show("Report sent. Thank you.")
            } catch (error: ApiError) {
                problem = if (error is ApiError.Server && error.status == 409) {
                    "You already reported this."
                } else {
                    "Couldn't send the report. ${error.advice}"
                }
            }
            isSending = false
        }
    }

    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Screen("Report ${target.kind.name.lowercase()}", onDismiss) { modifier ->
            Column(modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(vertical = 16.dp)) {
                Text(
                    "Reason", Modifier.padding(horizontal = 16.dp).semantics { heading() }, Theme.textPrimary,
                    style = Theme.title,
                )
                Column(Modifier.selectableGroup()) {
                    ReportReason.entries.forEach {
                        Row(
                            Modifier.fillMaxWidth()
                                .selectable(it == reason, role = Role.RadioButton) { reason = it }
                                .heightIn(min = 48.dp).padding(horizontal = 16.dp),
                            Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
                        ) {
                            RadioButton(it == reason, onClick = null)
                            Text(it.title, color = Theme.textPrimary, style = Theme.body)
                        }
                    }
                }
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                    OutlinedTextField(
                        details, { details = it }, Modifier.fillMaxWidth(), textStyle = Theme.body,
                        label = { Text("Additional details (optional)", style = Theme.body) },
                        placeholder = { Text("What should we know?", style = Theme.body) },
                        minLines = 3, maxLines = 8, shape = RectangleShape,
                    )
                    problem?.let { Text(it, color = Theme.warning, style = Theme.body) }
                    PrimaryButton("Send report", isWorking = isSending, onClick = ::send)
                }
            }
        }
    }
}
