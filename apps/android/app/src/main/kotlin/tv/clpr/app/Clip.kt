package tv.clpr.app

import kotlin.time.Instant
import kotlinx.serialization.Serializable

@Serializable
data class Clip(
    val id: String,
    val title: String,
    val broadcasterName: String,
    val gameName: String?,
    val thumbnailUrl: String?,
    val duration: Double?,
    val viewCount: Int,
    val createdAt: Instant,
    val isNsfw: Boolean,
)

@Serializable
class ClipResponse(val data: List<Clip>, val meta: PageMeta)

@Serializable
class PageMeta(val hasNext: Boolean)
