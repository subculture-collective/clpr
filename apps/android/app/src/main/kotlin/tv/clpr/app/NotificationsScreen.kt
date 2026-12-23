package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Icon
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.cancel

/** The list for the chosen filter. It keeps its place when a notification is opened and closed. */
class InboxModel(private val api: ApiClient) : ViewModel() {
    var filter by mutableStateOf(InboxFilter.All)
        private set
    var list by mutableStateOf(list(filter))
        private set

    fun choose(chosen: InboxFilter) {
        if (chosen == filter) return
        list.viewModelScope.cancel()
        filter = chosen
        list = list(chosen)
    }

    private fun list(filter: InboxFilter) =
        PagedListModel(InboxItem::id) { page: Int? -> api.notifications(filter, page ?: 1) }

    override fun onCleared() {
        list.viewModelScope.cancel()
    }
}

@Composable
fun NotificationsScreen(nav: Navigator, onPreferences: () -> Unit) {
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { InboxModel(api) }
    val uriHandler = LocalUriHandler.current
    var deleting by remember { mutableStateOf<InboxItem?>(null) }
    LaunchedEffect(Unit) { session.refreshUnread() }

    fun setRead(id: String, isRead: Boolean) = model.list.update { items ->
        items.map {
            if (it.id != id || it.isRead == isRead) return@map it
            session.unread = (session.unread + if (isRead) -1 else 1).coerceAtLeast(0)
            it.copy(isRead = isRead)
        }
    }

    fun markRead(item: InboxItem) {
        if (item.isRead) return
        session.perform("read notifications", "Couldn't mark it as read.") {
            setRead(item.id, true)
            try {
                api.markRead(item.id)
            } catch (error: ApiError) {
                setRead(item.id, false)
                throw error
            }
        }
    }

    fun open(item: InboxItem) {
        markRead(item)
        when (val found = item.destination(session.account?.username.orEmpty())) {
            is InboxItem.Destination.Screen -> nav.open(found.route)
            is InboxItem.Destination.Web -> uriHandler.openUri(found.url)
            null -> {}
        }
    }

    fun markAllRead() = session.perform("read notifications", "Couldn't mark them as read.") {
        api.markAllNotificationsRead()
        model.list.update { items -> items.map { it.copy(isRead = true) } }
        session.unread = 0
    }

    Screen(
        "Notifications", nav::back,
        actions = {
            OverflowMenu("More") { close ->
                if (session.unread > 0) MenuItem("Mark all as read") { close(); markAllRead() }
                MenuItem("Preferences") { close(); onPreferences() }
            }
        },
    ) { modifier ->
        Column(modifier) {
            SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
                InboxFilter.entries.forEach { filter ->
                    SegmentedButton(filter == model.filter, { model.choose(filter) }, RectangleShape, icon = {}) {
                        val count = if (filter == InboxFilter.Unread) session.unread else 0
                        Text(if (count > 0) "${filter.title} (${count.formatted})" else filter.title, style = Theme.body)
                    }
                }
            }
            val copy = when (model.filter) {
                InboxFilter.All -> ListCopy(
                    "notifications", "No notifications", "You'll see notifications here when you get them.",
                )
                InboxFilter.Unread -> ListCopy("notifications", "No unread notifications", "You're all caught up.")
                InboxFilter.Read -> ListCopy(
                    "notifications", "No read notifications", "You haven't read any notifications yet.",
                )
            }
            key(model.list) {
                PagedList(model.list, copy) { _, item ->
                    NotificationRow(item, onOpen = { open(item) }, onRead = { markRead(item) }) { deleting = item }
                }
            }
        }
    }
    deleting?.let { item ->
        ConfirmDialog("Delete this notification?", null, "Delete", { deleting = null }) {
            session.perform("delete notifications", "Couldn't delete the notification.") {
                api.deleteNotification(item.id)
                model.list.update { items -> items.filter { it.id != item.id } }
                session.refreshUnread()
            }
        }
    }
}

@Composable
private fun NotificationRow(item: InboxItem, onOpen: () -> Unit, onRead: () -> Unit, onDelete: () -> Unit) {
    Row(Modifier.fillMaxWidth().background(if (item.isRead) Theme.background else Theme.surface)) {
        Row(
            Modifier.weight(1f).clickable(role = Role.Button, onClick = onOpen).padding(16.dp),
            Arrangement.spacedBy(12.dp),
        ) {
            val accent = if (item.isRead) Theme.textTertiary else Theme.link
            Icon(painterResource(item.icon), contentDescription = null, tint = accent)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(item.title, color = Theme.textPrimary, style = Theme.title)
                if (item.message.isNotEmpty()) Text(item.message, color = Theme.textSecondary, style = Theme.body)
                // Being unread is said, not only coloured.
                Text(
                    listOfNotNull("New".takeUnless { item.isRead }, item.sourceDisplayName, item.createdAt.ago)
                        .joinToString(" · "),
                    color = accent, style = Theme.data,
                )
            }
        }
        Box(Modifier.padding(top = 8.dp, end = 4.dp)) {
            OverflowMenu("More for ${item.title}: ${item.message.take(40)}", Theme.textTertiary) { close ->
                if (!item.isRead) MenuItem("Mark as read") { close(); onRead() }
                MenuItem("Delete") { close(); onDelete() }
            }
        }
    }
}
