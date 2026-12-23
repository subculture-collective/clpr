package tv.clpr.app

import androidx.annotation.Keep
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.time.format.FormatStyle
import kotlinx.serialization.Serializable

/** A named set of clips that has its own screen. [id] is the slug for a topic. */
@Serializable
data class ClipCollection(val kind: Kind, val id: String, val title: String) {
    @Keep
    enum class Kind { Creator, Category, Topic, ClippedBy }
}

@Serializable
class Topic(val id: String, val name: String, val slug: String, val description: String?) {
    val collection get() = ClipCollection(ClipCollection.Kind.Topic, slug, name)
}

@Serializable
class ClipTopic(val topicSlug: String, val topicName: String) {
    val collection get() = ClipCollection(ClipCollection.Kind.Topic, topicSlug, topicName)
}

/** A Twitch category, usually a game. */
@Serializable
class Category(val id: String, val twitchGameId: String, val name: String, val recentClipCount: Int) {
    val collection get() = ClipCollection(ClipCollection.Kind.Category, twitchGameId, name)
}

@Serializable
class Creator(
    val broadcasterId: String,
    val broadcasterName: String,
    val totalClips: Int,
    val latestClipThumbnail: String?,
    val twitchCategoryName: String?,
) {
    val collection get() = ClipCollection(ClipCollection.Kind.Creator, broadcasterId, broadcasterName)
}

/**
 * One place in the creator index. A creator can appear under several headings.
 * [liveDetail] says who is watching a creator who is live.
 */
class CreatorListing(val heading: String, val creator: Creator, val liveDetail: String? = null)

/** A creator who is on air. */
@Serializable
class LiveCreator(
    val broadcasterId: String,
    val userName: String?,
    val userLogin: String?,
    val streamTitle: String?,
    val viewerCount: Int,
)

/** A playlist under its heading in Browse. */
class PlaylistListing(val heading: String, val playlist: Playlist)

/**
 * One day's ranking of clips. It says nothing about a video: the API doesn't
 * report whether an edition was published on YouTube. [size] is how many clips
 * were ranked; [clips] has fewer once some were removed.
 */
@Serializable
class CountdownEdition(
    /** A calendar day without a time zone, like "2026-11-16". */
    val editionDate: String,
    val seriesSlug: String,
    val seriesName: String,
    val size: Int,
    val clips: List<CountdownClip>,
) {
    val title get() = "Top $size: $seriesName"
    val day get() = countdownDay(editionDate)
}

/** "November 16, 2026" for "2026-11-16". */
fun countdownDay(date: String, style: FormatStyle = FormatStyle.LONG): String = try {
    LocalDate.parse(date).format(DateTimeFormatter.ofLocalizedDate(style))
} catch (_: DateTimeParseException) {
    date
}

@Serializable
class CountdownClip(
    val position: Int,
    val clipId: String,
    val title: String,
    val broadcasterName: String,
    val thumbnailUrl: String?,
)

@Serializable
class Playlist(
    val id: String,
    val title: String,
    val description: String?,
    val clipCount: Int,
    val visibility: PlaylistVisibility?,
    val previewClips: List<Preview>?,
    val likeCount: Int = 0,
) {
    /** How many clips it has, and how many people like it once any do. */
    val counts get() = listOfNotNull(count(clipCount, "clip"), likeCount.takeIf { it > 0 }?.let { count(it, "like") })

    /** The API leaves most clip fields empty here, so this isn't a [Clip]. */
    @Serializable
    class Preview(val thumbnailUrl: String?, val isNsfw: Boolean)

    val route get() = PlaylistRoute(id, title)
    val image get() = previewClips?.firstOrNull { !it.isNsfw && it.thumbnailUrl != null }?.thumbnailUrl
}

// Responses. The API sends null for some empty lists.

@Serializable
class TopicResponse(val categories: List<Topic>?)

@Serializable
class TopicClips(val clips: List<Clip>?, val hasMore: Boolean)

@Serializable
class ClipTopicResponse(val topics: List<ClipTopic>)

@Serializable
class CategoryResponse(val games: List<Category>?, val hasMore: Boolean)

@Serializable
class CreatorResponse(val data: Rails) {
    @Serializable
    class Rails(val trending: List<Creator>, val rising: List<Creator>, val new: List<Creator>)
}

@Serializable
class CountdownResponse(val data: List<CountdownEdition>, val meta: Meta) {
    @Serializable
    class Meta(val nextBefore: String?)
}

@Serializable
class CountdownDetail(val data: CountdownEdition)

@Serializable
class PlaylistResponse(val data: List<Playlist>, val meta: PageMeta)
