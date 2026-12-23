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
    val commentCount: Int? = null,
    val createdAt: Instant,
    val isNsfw: Boolean,
    /** On search results only; see [excerpt]. */
    val transcriptSnippet: String?,
)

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
