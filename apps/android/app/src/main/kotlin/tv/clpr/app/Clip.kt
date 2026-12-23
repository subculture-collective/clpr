package tv.clpr.app

import kotlin.time.Instant
import kotlinx.serialization.Serializable

@Serializable
data class Clip(
    val id: String,
    val twitchClipId: String,
    /** The clip's page where it came from, which is a file's address for an uploaded clip. */
    val twitchClipUrl: String,
    val title: String,
    val creatorName: String,
    /** Twitch's identifier of whoever made the clip. */
    val creatorId: String? = null,
    val broadcasterName: String,
    val broadcasterId: String?,
    val gameName: String?,
    /** Twitch's category identifier. */
    val gameId: String?,
    val thumbnailUrl: String?,
    val duration: Double?,
    val viewCount: Int,
    val voteScore: Int = 0,
    val commentCount: Int? = null,
    val createdAt: Instant,
    val isNsfw: Boolean,
    /** On search results only; see [excerpt]. */
    val transcriptSnippet: String?,
    /** 1 or -1 when the person signed in has voted. */
    val userVote: Int? = null,
    val isFavorited: Boolean? = null,
    val submittedBy: Submitter? = null,
    /** "twitch", "external" for a clip from another site, or "upload". */
    val sourceType: String? = null,
    /** The other site, like "youtube". */
    val sourcePlatform: String? = null,
    /** Where clpr serves an uploaded clip from. It can lack the scheme and host. */
    val videoUrl: String? = null,
    /** An uploaded clip has this in place of [duration]. */
    val durationSeconds: Double? = null,
    /** On the creator dashboard only. */
    val isHidden: Boolean? = null,
) {
    @Serializable
    data class Submitter(val username: String, val displayName: String)

    /** How long it is, wherever it came from. */
    val length get() = duration ?: durationSeconds

    /** Which player shows it. A clip from another site only plays there. */
    enum class Player { Twitch, Video, None }

    val player get() = when {
        videoUrl != null -> Player.Video
        sourceType == "external" || sourceType == "upload" -> Player.None
        else -> Player.Twitch
    }

    /** The site it came from, or null for a clip that was uploaded to clpr. */
    val origin get() = when (sourceType) {
        "upload" -> null
        "external" -> when (sourcePlatform) {
            "youtube", "youtube_shorts" -> "YouTube"
            "tiktok" -> "TikTok"
            "kick" -> "Kick"
            else -> "its own site"
        }
        else -> "Twitch"
    }
}

@Serializable
class ClipResponse(val data: List<Clip>, val meta: PageMeta)

@Serializable
class ClipDetailResponse(val data: Clip)

@Serializable
class PageMeta(val hasNext: Boolean)
