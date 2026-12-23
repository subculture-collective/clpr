package tv.clpr.app

import kotlin.time.Instant
import kotlinx.serialization.Serializable

@Serializable
data class Clip(
    val id: String,
    val twitchClipId: String,
    val twitchClipUrl: String,
    val title: String,
    val creatorName: String,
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
) {
    @Serializable
    data class Submitter(val username: String, val displayName: String)
}

@Serializable
class ClipResponse(val data: List<Clip>, val meta: PageMeta)

@Serializable
class ClipDetailResponse(val data: Clip)

@Serializable
class SearchResponse(val results: Results, val meta: Meta) {
    @Serializable
    class Results(val clips: List<Clip>)

    @Serializable
    class Meta(val totalPages: Int)
}

@Serializable
class PageMeta(val hasNext: Boolean)
