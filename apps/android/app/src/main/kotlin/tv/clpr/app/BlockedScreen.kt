package tv.clpr.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable

@Serializable
private class BlockedUsers(val data: List<Person>?, val pagination: Pagination) {
    @Serializable
    class Pagination(val total: Int)
}

suspend fun ApiClient.block(userId: String) {
    text(Method.POST, "users/$userId/block")
}

suspend fun ApiClient.unblock(userId: String) {
    text(Method.DELETE, "users/$userId/block")
}

suspend fun ApiClient.blockedUsers(offset: Int, limit: Int = 50): Page<Person, Int> {
    val found = get<BlockedUsers>("users/me/blocked", "offset" to "$offset", "limit" to "$limit")
    val users = found.data.orEmpty()
    val next = offset + users.size
    return Page(users, next.takeIf { it < found.pagination.total && users.isNotEmpty() })
}

/** Unblocked rows stay until the list is reloaded, so a slip can be undone. */
class BlockedModel : ViewModel() {
    var unblocked by mutableStateOf(emptySet<String>())

    fun flip(id: String) {
        unblocked = if (id in unblocked) unblocked - id else unblocked + id
    }
}

@Composable
fun BlockedScreen(onBack: () -> Unit, onOpen: (String) -> Unit) = Screen("Blocked users", onBack) { modifier ->
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { BlockedModel() }
    val list = viewModel { PagedListModel(Person::id) { offset: Int? -> api.blockedUsers(offset ?: 0) } }
    PagedList(
        list,
        ListCopy("blocked users", "Nobody is blocked", "You can block someone from their profile or one of their comments."),
        modifier,
    ) { _, user ->
        val isBlocked = user.id !in model.unblocked
        BlockedRow(user, isBlocked, { onOpen(user.username) }) {
            val failure = "Couldn't ${if (isBlocked) "unblock" else "block"} ${user.displayName}."
            session.perform("manage blocked users", failure) {
                model.flip(user.id)
                try {
                    if (isBlocked) api.unblock(user.id) else api.block(user.id)
                } catch (error: ApiError) {
                    model.flip(user.id)
                    throw error
                }
            }
        }
    }
}

@Composable
private fun BlockedRow(user: Person, isBlocked: Boolean, onOpen: () -> Unit, onToggle: () -> Unit) {
    val action = if (isBlocked) "Unblock" else "Block"
    Row(
        Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        PersonSummary(user, Modifier.weight(1f).clickable(role = Role.Button, onClick = onOpen))
        TextButton(
            onToggle,
            Modifier.heightIn(min = 48.dp).semantics { contentDescription = "$action ${user.displayName}" },
        ) { Text(action, color = Theme.link, style = Theme.title) }
    }
}
