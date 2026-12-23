package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
private class ModeratorList(val items: List<AdminUser>? = null, val page: Int, val totalPages: Int)

suspend fun ApiClient.moderators(page: Int): Page<AdminUser, Int> {
    val found = get<ModeratorList>("admin/moderators", "page" to "$page", "limit" to "25")
    return Page(found.items.orEmpty(), if (found.page < found.totalPages) page + 1 else null)
}

suspend fun ApiClient.addModerator(id: String, reason: String) {
    text(
        Method.POST, "admin/moderators",
        buildJsonObject {
            put("user_id", id)
            if (reason.isNotEmpty()) put("reason", reason)
        },
    )
}

suspend fun ApiClient.confirmModerator(id: String) {
    text(Method.PATCH, "admin/moderators/$id", buildJsonObject { put("reason", "Platform moderator access reviewed") })
}

suspend fun ApiClient.revokeModerator(id: String) {
    text(Method.DELETE, "admin/moderators/$id", buildJsonObject { put("reason", "Platform moderator access revoked") })
}

/** Who can moderate all of clpr. */
@Composable
fun ModeratorsScreen(onBack: () -> Unit) {
    val session = LocalSession.current
    val api = session.api
    var isAdding by rememberSaveable { mutableStateOf(false) }
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    Screen(
        "Moderators", onBack,
        actions = {
            IconButton({ isAdding = true }) { Icon(painterResource(R.drawable.ic_add), "Add moderator") }
        },
    ) { modifier ->
        val model = viewModel { PagedListModel(AdminUser::id) { page: Int? -> api.moderators(page ?: 1) } }
        ReloadAfterDecisions(model::reload)
        PagedList(
            model, ListCopy("moderators", "No moderators", "Add someone with the plus button."), modifier,
        ) { _, moderator ->
            Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
                Column(Modifier.semantics(mergeDescendants = true) {}) {
                    Text(moderator.displayName, color = Theme.textPrimary, style = Theme.title)
                    Text("@${moderator.username}", color = Theme.textTertiary, style = Theme.data)
                }
                SecondaryButton(
                    "Confirm access",
                    Modifier.semantics { contentDescription = "Confirm access for ${moderator.displayName}" },
                ) {
                    session.decide("Couldn't confirm their access.") {
                        api.confirmModerator(moderator.id)
                        session.show("Access confirmed.")
                    }
                }
                SecondaryButton(
                    "Revoke", Modifier.semantics { contentDescription = "Revoke ${moderator.displayName}" },
                ) {
                    confirmation = Confirmation(
                        "Revoke moderator access?",
                        "${moderator.displayName} will lose site-wide moderator access.",
                        "Revoke", "Couldn't revoke their access.",
                    ) {
                        api.revokeModerator(moderator.id)
                        session.show("Access revoked.")
                    }
                }
            }
        }
    }
    if (isAdding) AddModeratorDialog { isAdding = false }
    Confirm(confirmation) { confirmation = null }
}

/** The website asks for a user ID; a phone can search for the person instead. */
@Composable
private fun AddModeratorDialog(onDismiss: () -> Unit) {
    val session = LocalSession.current
    var text by rememberSaveable { mutableStateOf("") }
    var found by remember { mutableStateOf(emptyList<AdminUser>()) }
    var chosen by remember { mutableStateOf<AdminUser?>(null) }
    var reason by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(text) {
        val search = text.trim()
        if (search.length < 2) {
            found = emptyList()
            return@LaunchedEffect
        }
        delay(300)
        found = try {
            session.api.people(search = search, role = "user", perPage = 10).users.orEmpty()
        } catch (_: ApiError) {
            emptyList()
        }
    }
    FormDialog(
        "Add moderator", "Add", "Couldn't add them.", chosen != null, onDismiss,
        onSave = {
            val person = chosen ?: return@FormDialog
            session.api.addModerator(person.id, reason.trim())
            session.show("${person.displayName} is now a moderator.")
            session.moderationVersion++
        },
    ) {
        FormField("Search by username", text, { text = it }, limit = 50)
        found.forEach { person ->
            val isChosen = chosen?.id == person.id
            Row(
                Modifier.fillMaxWidth().selectable(isChosen, role = Role.RadioButton) { chosen = person }
                    .heightIn(min = 48.dp),
                Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
            ) {
                RadioButton(isChosen, onClick = null)
                Column {
                    Text(person.displayName, color = Theme.textPrimary, style = Theme.body)
                    Text("@${person.username}", color = Theme.textSecondary, style = Theme.data)
                }
            }
        }
        FormField("Reason (optional)", reason, { reason = it }, limit = 500)
        Text(
            chosen?.let { "${it.displayName} will be able to moderate all of clpr." } ?: "Choose the person to add.",
            color = Theme.textSecondary, style = Theme.body,
        )
    }
}
