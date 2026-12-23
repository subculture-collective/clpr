package tv.clpr.app

import androidx.annotation.Keep
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

@Serializable
data class Profile(
    val id: String,
    val username: String,
    val displayName: String,
    val avatarUrl: String?,
    val bio: String?,
    /** JSON inside a string. */
    val socialLinks: String?,
    val karmaPoints: Int,
    val isBanned: Boolean,
    val followerCount: Int,
    val followingCount: Int,
    val createdAt: Instant,
    val stats: Stats,
    val isFollowing: Boolean,
) {
    @Serializable
    data class Stats(val clipsSubmitted: Int)

    val links get() = SocialLinks.parse(socialLinks)

    fun following(follows: Boolean) = if (follows == isFollowing) this else {
        copy(isFollowing = follows, followerCount = followerCount + if (follows) 1 else -1)
    }
}

/** One link a profile lists: where it is, what was entered, and where it leads. */
data class SocialLink(val name: String, val value: String, val url: String?)

@Serializable
data class SocialLinks(
    val twitter: String? = null,
    val twitch: String? = null,
    val discord: String? = null,
    val youtube: String? = null,
    val website: String? = null,
) {
    val listed: List<SocialLink>
        get() = listOfNotNull(
            link("Website", website) { it },
            link("Twitch", twitch) { "https://www.twitch.tv/$it" },
            link("YouTube", youtube) { "https://www.youtube.com/@$it" },
            link("X", twitter) { "https://x.com/$it" },
            link("Discord", discord) { null },
        )

    private fun link(name: String, value: String?, address: (String) -> String?): SocialLink? {
        if (value.isNullOrEmpty()) return null
        // People enter either a handle or a whole address. Only web addresses become links.
        val text = if ("://" in value) value else address(value.removePrefix("@"))
        return SocialLink(name, value, text?.toHttpUrlOrNull()?.toString())
    }

    companion object {
        fun parse(text: String?) = try {
            text?.let { json.decodeFromString<SocialLinks>(it) } ?: SocialLinks()
        } catch (_: SerializationException) {
            SocialLinks()
        }
    }
}

@Serializable
data class Reputation(
    val rank: String,
    val badges: List<Badge>?,
    val karmaPoints: Int = 0,
    val trustScore: Int = 0,
    val engagementScore: Int = 0,
    val stats: Stats? = null,
) {
    @Serializable
    data class Badge(val id: String, val name: String, val description: String, val icon: String = "")

    @Serializable
    data class Stats(val totalComments: Int, val totalVotesCast: Int, val totalClipsSubmitted: Int)
}

@Serializable
data class KarmaBreakdown(val clipKarma: Int, val commentKarma: Int)

@Serializable
private class Karma(val breakdown: KarmaBreakdown)

@Serializable
data class UserComment(val id: String, val clipId: String, val content: String, val voteScore: Int, val createdAt: Instant)

@Serializable
private class UserComments(val comments: List<UserComment>?, val hasMore: Boolean)

@Serializable
data class ActivityItem(
    val id: String,
    val username: String,
    val activityType: String,
    val clipId: String?,
    val clipTitle: String?,
    val targetUser: String?,
    val createdAt: Instant,
) {
    val sentence: String
        get() {
            val did = when (activityType) {
                "clip_submitted" -> "submitted a clip"
                "upvote" -> "upvoted a clip"
                "downvote" -> "downvoted a clip"
                "comment" -> "commented"
                "user_followed" -> "followed ${targetUser ?: "a user"}"
                "broadcaster_followed" -> "followed a creator"
                else -> "was active"
            }
            return "$username $did"
        }
}

/** The lists a profile opens. [path] is the end of the address they come from. */
// Navigation reads it by name, which shrinking would change.
@Keep
enum class ProfileList(val title: String, val path: String) {
    Clips("Clips", "clips"), Comments("Comments", "comments"), Activity("Activity", "activity"),
    Followers("Followers", "followers"), Following("Following", "following"),
    Upvoted("Upvoted", "upvoted"), Downvoted("Downvoted", "downvoted"),
}

private fun paged(page: Int) = arrayOf("page" to "$page", "limit" to "20")

suspend fun ApiClient.profile(username: String): Profile =
    get<Envelope<Profile>>("users/by-username/$username", "full" to "true").data

suspend fun ApiClient.follow(userId: String) {
    text(Method.POST, "users/$userId/follow")
}

suspend fun ApiClient.unfollow(userId: String) {
    text(Method.DELETE, "users/$userId/follow")
}

suspend fun ApiClient.reputation(userId: String): Reputation = get("users/$userId/reputation")

suspend fun ApiClient.karma(userId: String): KarmaBreakdown =
    get<Karma>("users/$userId/karma", "limit" to "1").breakdown

suspend fun ApiClient.clips(userId: String, list: ProfileList, page: Int): Page<Clip, Int> =
    get<ListEnvelope<Clip>>("users/$userId/${list.path}", *paged(page)).page(page)

suspend fun ApiClient.comments(userId: String, page: Int): Page<UserComment, Int> {
    val found = get<UserComments>("users/$userId/comments", *paged(page))
    return Page(found.comments.orEmpty(), if (found.hasMore) page + 1 else null)
}

suspend fun ApiClient.activity(userId: String, page: Int): Page<ActivityItem, Int> =
    get<ListEnvelope<ActivityItem>>("users/$userId/activity", *paged(page)).page(page)

/** [list] is Followers or Following. */
suspend fun ApiClient.people(userId: String, list: ProfileList, page: Int): Page<Person, Int> =
    get<ListEnvelope<Person>>("users/$userId/${list.path}", *paged(page)).page(page)

/** The server replaces both, so an empty bio removes it. */
suspend fun ApiClient.updateProfile(displayName: String, bio: String) {
    text(
        Method.PUT, "users/me/profile",
        buildJsonObject {
            put("display_name", displayName)
            put("bio", bio)
        },
    )
}

/** Replaces every link; ones left out are removed. */
suspend fun ApiClient.updateSocialLinks(links: SocialLinks) {
    text(Method.PUT, "users/me/social-links", json.encodeToJsonElement(links).jsonObject)
}
