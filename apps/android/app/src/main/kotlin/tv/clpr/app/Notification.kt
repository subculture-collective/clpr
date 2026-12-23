package tv.clpr.app

import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

/** One notification. Android already has a `Notification`. */
@Serializable
data class InboxItem(
    val id: String,
    val type: String,
    val title: String,
    val message: String,
    /** A path on the website, or a whole address. */
    val link: String?,
    val isRead: Boolean,
    val createdAt: Instant,
    val sourceDisplayName: String?,
) {
    /** Where tapping it leads. [ownUsername] is who it was sent to. */
    fun destination(ownUsername: String): Destination? {
        val link = link ?: return null
        if (link.startsWith("https://")) return Destination.Web(link)
        if (!link.startsWith("/") || link.startsWith("//")) return null
        val parts = link.split('/', '?', '#').filter(String::isNotEmpty)
        val kind = parts.firstOrNull()
        val name = parts.getOrNull(1)
        return when {
            (kind == "clip" || kind == "clips") && name != null && identifier.matches(name) -> Destination.Clip(name)
            kind == "user" && name != null -> Destination.User(name)
            kind == "profile" && name == null -> Destination.User(ownUsername)
            else -> Destination.Web("https://clpr.tv$link")
        }
    }

    sealed interface Destination {
        data class Clip(val id: String) : Destination
        data class User(val username: String) : Destination
        data class Web(val url: String) : Destination
    }

    private companion object {
        val identifier = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
    }
}

enum class InboxFilter(val title: String) { All("All"), Unread("Unread"), Read("Read") }

@Serializable
private class Inbox(val notifications: List<InboxItem>?, val hasMore: Boolean)

@Serializable
private class UnreadCount(val unreadCount: Int)

@Serializable
private class ResetPreferences(val preferences: JsonObject)

suspend fun ApiClient.notifications(filter: InboxFilter, page: Int): Page<InboxItem, Int> {
    val found = get<Inbox>("notifications", "filter" to filter.name.lowercase(), "page" to "$page", "limit" to "20")
    return Page(found.notifications.orEmpty(), if (found.hasMore) page + 1 else null)
}

suspend fun ApiClient.unreadNotifications(): Int = get<UnreadCount>("notifications/count").unreadCount

suspend fun ApiClient.markRead(notificationId: String) {
    text(Method.PUT, "notifications/$notificationId/read")
}

suspend fun ApiClient.markAllNotificationsRead() {
    text(Method.PUT, "notifications/read-all")
}

suspend fun ApiClient.deleteNotification(id: String) {
    text(Method.DELETE, "notifications/$id")
}

/**
 * Switches and words, keyed as the API names them, like "notify_replies". They are sent back
 * as they came, as the server turns off any switch that is left out.
 */
suspend fun ApiClient.notificationPreferences(): JsonObject = get("notifications/preferences")

suspend fun ApiClient.updateNotificationPreferences(preferences: JsonObject) {
    text(Method.PUT, "notifications/preferences", preferences)
}

suspend fun ApiClient.resetNotificationPreferences(): JsonObject =
    send<ResetPreferences>(Method.POST, "notifications/preferences/reset").preferences
