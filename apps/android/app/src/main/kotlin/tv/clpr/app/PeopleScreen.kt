package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.clickable
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Duration.Companion.milliseconds
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Serializable
data class PeopleRoute(val playlistId: String, val canManage: Boolean)

/**
 * The people who may see or change someone's playlist. The owner and admins change who is here; others who
 * were added only look.
 */
@Composable
fun PeopleScreen(playlistId: String, canManage: Boolean, onBack: () -> Unit) = Screen("People", onBack) { modifier ->
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { LoadedModel { api.collaborators(playlistId) } }
    var search by rememberSaveable { mutableStateOf("") }
    var found by remember { mutableStateOf(emptyList<Person>()) }
    LaunchedEffect(search) {
        delay(300.milliseconds)
        if (search.isBlank()) return@LaunchedEffect
        try {
            found = api.people(search.trim())
        } catch (_: ApiError) {
        }
    }

    fun change(failure: String, request: suspend () -> Unit) = session.perform("share playlists", failure) {
        try {
            request()
        } finally {
            model.reload(isQuiet = true)
        }
    }

    Column(modifier) {
        if (canManage) {
            FormField(
                "Find people", search, { search = it }, limit = 100, Modifier.padding(16.dp),
                keyboard = KeyboardOptions(autoCorrectEnabled = false),
            )
        }
        Loaded(model, "people") { people ->
            when {
                search.isNotBlank() -> LazyColumn(Modifier.fillMaxSize()) {
                    items(found.filter { person -> people.none { it.userId == person.id } }, Person::id) { person ->
                        PersonRow(person, "Add") { close ->
                            Permission.entries.forEach {
                                MenuItem(it.title) {
                                    close()
                                    search = ""
                                    change("Couldn't add ${person.displayName}.") { api.addCollaborator(person.id, it, playlistId) }
                                }
                            }
                        }
                    }
                }
                people.isEmpty() -> Message(
                    "Nobody else yet",
                    if (canManage) "Search for someone by name to let them see or change this playlist." else "",
                )
                else -> LazyColumn(Modifier.fillMaxSize()) {
                    items(people, Collaborator::userId) { person ->
                        val name = person.user.displayName
                        val menu: @Composable (() -> Unit) -> Unit = { close ->
                            Permission.entries.forEach {
                                MenuItem(it.title) {
                                    close()
                                    change("Couldn't change what $name can do.") { api.setPermission(person.userId, it, playlistId) }
                                }
                            }
                            MenuItem("Remove") {
                                close()
                                change("Couldn't remove $name.") { api.removeCollaborator(person.userId, playlistId) }
                            }
                        }
                        PersonRow(person.user, person.permission.title, menu.takeIf { canManage })
                    }
                }
            }
        }
    }
}

/** Tapping the row opens [menu], if there is one. */
@Composable
private fun PersonRow(person: Person, detail: String, menu: @Composable ((close: () -> Unit) -> Unit)?) {
    var isOpen by remember { mutableStateOf(false) }
    Column {
        val opens = if (menu == null) Modifier else Modifier.clickable(role = Role.DropdownList) { isOpen = true }
        Row(
            Modifier.fillMaxWidth().then(opens).semantics(mergeDescendants = true) {}.padding(16.dp),
            Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
        ) {
            Avatar(person.avatarUrl, person.displayName)
            Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
                Text(person.displayName, color = Theme.textPrimary, style = Theme.title)
                Text("@${person.username}", color = Theme.textTertiary, style = Theme.data)
            }
            Text(detail, color = if (menu == null) Theme.textSecondary else Theme.link, style = Theme.body)
        }
        if (menu != null) {
            DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) { menu { isOpen = false } }
        }
        HorizontalDivider(color = Theme.border)
    }
}

@Serializable
class Collaborator(val userId: String, val user: Person, val permission: Permission)

suspend fun ApiClient.people(text: String): List<Person> =
    get<ListEnvelope<Person>>("users/autocomplete", "q" to text).data.orEmpty()

suspend fun ApiClient.collaborators(playlistId: String): List<Collaborator> =
    get<ListEnvelope<Collaborator>>("playlists/$playlistId/collaborators").data.orEmpty()

suspend fun ApiClient.addCollaborator(userId: String, permission: Permission, playlistId: String) {
    text(
        Method.POST, "playlists/$playlistId/collaborators",
        buildJsonObject {
            put("user_id", userId)
            put("permission", permission.name.lowercase())
        },
    )
}

suspend fun ApiClient.setPermission(userId: String, permission: Permission, playlistId: String) {
    text(
        Method.PATCH, "playlists/$playlistId/collaborators/$userId",
        buildJsonObject { put("permission", permission.name.lowercase()) },
    )
}

suspend fun ApiClient.removeCollaborator(userId: String, playlistId: String) {
    text(Method.DELETE, "playlists/$playlistId/collaborators/$userId")
}
