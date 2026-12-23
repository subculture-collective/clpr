package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.launch

/**
 * A form over the whole screen, which closes once [onSave] worked. When it doesn't, the form says [failure] and
 * what to do, or what [explain] makes of the error.
 */
@Composable
fun FormDialog(
    heading: String,
    action: String,
    failure: String,
    isComplete: Boolean,
    onDismiss: () -> Unit,
    onSave: suspend () -> Unit,
    explain: (ApiError) -> String? = { null },
    fields: @Composable () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var isSaving by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }
    // Leaving would hide how the save went.
    val dismiss = { if (!isSaving) onDismiss() }

    fun save() {
        isSaving = true
        problem = null
        scope.launch {
            try {
                onSave()
                onDismiss()
            } catch (error: ApiError) {
                problem = explain(error) ?: "$failure ${error.advice}"
            }
            isSaving = false
        }
    }

    Dialog(dismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Screen(heading, dismiss) { modifier ->
            Column(
                modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(16.dp),
                Arrangement.spacedBy(12.dp),
            ) {
                fields()
                problem?.let { Text(it, color = Theme.warning, style = Theme.body) }
                PrimaryButton(action, enabled = isComplete, isWorking = isSaving, onClick = ::save)
            }
        }
    }
}

@Composable
fun FormHeading(text: String, modifier: Modifier = Modifier) {
    Text(text, modifier.padding(top = 12.dp).semantics { heading() }, Theme.textPrimary, style = Theme.title)
}

/** Shows [chosen] and opens the other choices on a tap. */
@Composable
fun <Choice> ChoiceRow(
    title: String, choices: List<Choice>, chosen: Choice, name: (Choice) -> String, onChoose: (Choice) -> Unit,
) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().clickable(role = Role.DropdownList) { isOpen = true }.heightIn(min = 48.dp)
                .padding(vertical = 8.dp),
            Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
        ) {
            Text(title, Modifier.weight(1f), Theme.textPrimary, style = Theme.body)
            Text(name(chosen), color = Theme.link, style = Theme.body)
        }
        Box(Modifier.align(Alignment.BottomEnd)) {
            DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) {
                choices.forEach {
                    MenuItem(name(it), Modifier.semantics { selected = it == chosen }) { isOpen = false; onChoose(it) }
                }
            }
        }
    }
}

@Composable
fun SwitchRow(title: String, detail: String?, isOn: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(isOn, enabled, role = Role.Switch, onValueChange = onChange).heightIn(min = 48.dp)
            .padding(vertical = 8.dp),
        Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, color = Theme.textPrimary, style = Theme.body)
            detail?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
        }
        Switch(isOn, onCheckedChange = null, enabled = enabled)
    }
}
