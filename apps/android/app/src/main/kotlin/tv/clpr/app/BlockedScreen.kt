package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable

@Serializable
data class BlockedUser(val id: String, val username: String, val displayName: String, val avatarUrl: String?)

@Serializable
private class BlockedUsers(val data: List<BlockedUser>?, val pagination: Pagination) {
    @Serializable
    class Pagination(val total: Int)
}

suspend fun ApiClient.block(userId: String) {
    text(Method.POST, "users/$userId/block")
}

suspend fun ApiClient.unblock(userId: String) {
    text(Method.DELETE, "users/$userId/block")
}

suspend fun ApiClient.blockedUsers(offset: Int, limit: Int = 50): Page<BlockedUser, Int> {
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
fun BlockedScreen(onBack: () -> Unit) = Screen("Blocked users", onBack) { modifier ->
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { BlockedModel() }
    val list = viewModel { PagedListModel(BlockedUser::id) { offset: Int? -> api.blockedUsers(offset ?: 0) } }
    PagedList(
        list,
        ListCopy("blocked users", "Nobody is blocked", "You can block someone from one of their comments."),
        modifier,
    ) { _, user ->
        val isBlocked = user.id !in model.unblocked
        BlockedRow(user, isBlocked) {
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
private fun BlockedRow(user: BlockedUser, isBlocked: Boolean, onToggle: () -> Unit) {
    val action = if (isBlocked) "Unblock" else "Block"
    Row(
        Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Avatar(user.avatarUrl, user.displayName)
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
            Text(user.displayName, color = Theme.textPrimary, style = Theme.title)
            Text("@${user.username}", color = Theme.textTertiary, style = Theme.data)
        }
        TextButton(
            onToggle,
            Modifier.heightIn(min = 48.dp).semantics { contentDescription = "$action ${user.displayName}" },
        ) { Text(action, color = Theme.link, style = Theme.title) }
    }
}
