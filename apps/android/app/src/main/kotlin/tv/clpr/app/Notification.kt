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
    val icon get() = when (type) {
        "reply", "clip_comment" -> R.drawable.ic_comment
        "mention" -> R.drawable.ic_mention
        "vote_milestone", "clip_view_threshold", "clip_vote_threshold" -> R.drawable.ic_trending
        "badge_earned" -> R.drawable.ic_award
        "rank_up" -> R.drawable.ic_rank_up
        "favorited_clip_comment" -> R.drawable.ic_star
        "content_removed" -> R.drawable.ic_delete
        "warning" -> R.drawable.ic_warning
        "ban" -> R.drawable.ic_ban
        "submission_approved" -> R.drawable.ic_approved
        "submission_rejected" -> R.drawable.ic_rejected
        else -> R.drawable.ic_bell
    }

    /** Where tapping it leads. [ownUsername] is who it was sent to. */
    fun destination(ownUsername: String): Destination? {
        val link = link ?: return null
        if (link == "/profile") return Destination.Screen(UserRoute(ownUsername))
        val url = when {
            link.startsWith("https://") -> link
            link.startsWith("/") && !link.startsWith("//") -> "https://clpr.tv$link"
            else -> return null
        }
        return routeFor(url)?.let(Destination::Screen) ?: Destination.Web(url)
    }

    sealed interface Destination {
        data class Screen(val route: Any) : Destination
        data class Web(val url: String) : Destination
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
