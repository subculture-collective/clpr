package tv.clpr.app

import android.content.SharedPreferences
import androidx.annotation.Keep
import androidx.core.content.edit
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

/** What the first tab shows. It is kept on this device. */
@Serializable
data class FeedChoice(
    val scope: Scope = Scope.All,
    val sort: Sort = Sort.Trending,
    val timeframe: Timeframe = Timeframe.Day,
    val category: Named? = null,
    val tag: Named? = null,
    val length: Named? = null,
    val language: Named? = null,
    val hidesMature: Boolean = false,
) {
    @Keep
    enum class Scope(val label: String) { All("All clips"), Following("Following") }

    @Keep
    enum class Sort(val label: String) {
        Trending("Trending"), Popular("Most popular"), Top("Top rated"), Rising("Rising"), New("Newest"),
        Discussed("Most discussed"),
    }

    @Keep
    enum class Timeframe(val label: String) {
        Hour("Past hour"), Day("Past day"), Week("Past week"), Month("Past month"), Year("Past year"), All("All time"),
    }

    /** A category or tag, with the name to show for it. [id] is what the API takes. */
    @Serializable
    data class Named(val id: String, val name: String)

    val usesTimeframe get() = sort == Sort.Top || sort == Sort.Trending
    val sortSummary get() = if (usesTimeframe) "${sort.label} · ${label(timeframe)}" else sort.label

    /** Trending moves with new activity, so its longest time reaches back only as far as that was counted. */
    fun label(timeframe: Timeframe) =
        if (sort == Sort.Trending && timeframe == Timeframe.All) "Since tracking began" else timeframe.label

    /** The names of the filters that are on. */
    val filterNames get() = listOfNotNull(category?.name, tag?.name, length?.name, language?.name, NO_MATURE.takeIf { hidesMature })

    fun withoutFilters() = FeedChoice(scope, sort, timeframe)

    /** Takes off the filter shown as [name]. */
    fun without(name: String) = copy(
        category = category?.takeIf { it.name != name },
        tag = tag?.takeIf { it.name != name },
        length = length?.takeIf { it.name != name },
        language = language?.takeIf { it.name != name },
        hidesMature = hidesMature && name != NO_MATURE,
    )

    fun save(preferences: SharedPreferences) = preferences.edit { putString(KEY, json.encodeToString(this@FeedChoice)) }

    companion object {
        private const val KEY = "feed"
        private const val NO_MATURE = "No mature clips"

        val lengths = listOf(
            Named("duration/short", "Short, up to 30s"),
            Named("duration/medium", "Medium, 31 to 90s"),
            Named("duration/long", "Long, over 90s"),
        )

        fun saved(preferences: SharedPreferences): FeedChoice {
            val text = preferences.getString(KEY, null) ?: return FeedChoice()
            return try {
                json.decodeFromString<FeedChoice>(text)
            } catch (_: SerializationException) {
                FeedChoice()
            }
        }
    }
}

@Serializable
private class FeedResponse(val clips: List<Clip>?, val pagination: Pagination) {
    @Serializable
    class Pagination(val hasMore: Boolean, val cursor: String?)
}

@Serializable
private class FollowingResponse(val data: List<Clip>?, val pagination: Pagination) {
    @Serializable
    class Pagination(val totalPages: Int)
}

/**
 * The clips for [choice]. The feed filters by one tag at a time, so a choice that needs
 * two or more asks the clip list instead, which pages by number.
 */
suspend fun ApiClient.feed(choice: FeedChoice, cursor: String?): Page<Clip, String> {
    val tags = listOfNotNull(choice.tag, choice.length, choice.language).map { it.id }
    val query = mutableListOf("sort" to choice.sort.name.lowercase(), "limit" to "20")
    if (choice.usesTimeframe) query += "timeframe" to choice.timeframe.name.lowercase()
    choice.category?.let { query += "twitch_category_id" to it.id }

    val page = if (tags.size > 1) {
        val number = cursor?.toIntOrNull() ?: 1
        query += "page" to "$number"
        (choice.tag ?: choice.length)?.let { query += "tag" to it.id }
        choice.language?.let { query += "language" to it.id.removePrefix("lang/") }
        // With a tag and a length, leave out the other lengths.
        if (choice.tag != null && choice.length != null) {
            query += "exclude_tags" to FeedChoice.lengths.map { it.id }.filter { it != choice.length.id }.joinToString(",")
        }
        val found = get<ClipResponse>("clips", *query.toTypedArray())
        Page(found.data, if (found.meta.hasNext) "${number + 1}" else null)
    } else {
        tags.firstOrNull()?.let { query += "tag" to it }
        cursor?.let { query += "cursor" to it }
        val found = try {
            get<FeedResponse>("feeds/clips", *query.toTypedArray())
        } catch (error: ApiError.Server) {
            if (error.status != 409 || error.code != "RANKING_REFRESH_REQUIRED" || cursor == null) throw error
            // The ranking was rebuilt: start again, and the list drops the repeats.
            return feed(choice, null)
        }
        Page(found.clips.orEmpty(), found.pagination.cursor.takeIf { found.pagination.hasMore })
    }
    return if (choice.hidesMature) page.copy(items = page.items.filterNot { it.isNsfw }) else page
}

/** Clips from the creators and people the account follows. */
suspend fun ApiClient.followingFeed(page: Int): Page<Clip, String> {
    val found = get<FollowingResponse>("feeds/following", "page" to "$page", "limit" to "20")
    return Page(found.data.orEmpty(), if (page < found.pagination.totalPages) "${page + 1}" else null)
}
