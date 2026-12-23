package tv.clpr.app

import android.content.SharedPreferences
import androidx.annotation.Keep
import androidx.core.content.edit
import kotlin.time.Clock
import kotlin.time.Duration
import kotlin.time.Duration.Companion.days
import kotlin.time.Duration.Companion.hours
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException

/** [parameter] is the API's query parameter. */
@Keep
enum class SearchScope(val parameter: String, val label: String, val emptyAdvice: String) {
    Everything("q", "Everything", "Check the spelling or try fewer words."),

    /** Clips whose transcript contains exactly these words, in this order. */
    Said("said", "Said in clip", "No transcript has those exact words. Try fewer words."),
}

/** Which kind of result to list. */
@Keep
enum class SearchType(val parameter: String, val label: String) {
    All("all", "All"), Clips("clips", "Clips"), Creators("creators", "Creators"),
    Categories("twitch_categories", "Categories"), Tags("tags", "Tags"),
}

@Keep
enum class SearchSort(val label: String) { Relevance("Relevance"), Recent("Recent"), Popular("Popular") }

@Keep
enum class SearchAge(val label: String, val length: Duration?) {
    Any("Any time", null), Hour("Past hour", 1.hours), Day("Past day", 1.days), Week("Past week", 7.days),
    Month("Past month", 30.days),
}

/** One search: the words and how to narrow them. Saved ones are kept on this device. */
@Serializable
data class SearchRequest(
    val text: String = "",
    val scope: SearchScope = SearchScope.Everything,
    val type: SearchType = SearchType.All,
    val sort: SearchSort = SearchSort.Relevance,
    val age: SearchAge = SearchAge.Any,
    val category: FeedChoice.Named? = null,
    val language: FeedChoice.Named? = null,
    /** What a saved search is called, where it was given a name. */
    val name: String? = null,
) {
    /** The search itself, whatever it was saved as. */
    val unnamed get() = copy(name = null)

    /** A spoken phrase is only ever found in clips. */
    val shown get() = if (scope == SearchScope.Said) SearchType.Clips else type

    /** Sorting and filtering apply to clips. */
    val narrowsClips get() = shown == SearchType.All || shown == SearchType.Clips

    val filterNames get() = listOfNotNull(age.takeIf { it != SearchAge.Any }?.label, category?.name, language?.name)

    fun withoutFilters() = copy(age = SearchAge.Any, category = null, language = null)

    /** Takes off the filter shown as [name]. */
    fun without(name: String) = copy(
        age = if (age.label == name) SearchAge.Any else age,
        category = category?.takeIf { it.name != name },
        language = language?.takeIf { it.name != name },
    )

    /** What tells this search apart from others with the same words. */
    val summary
        get() = (
            listOfNotNull(
                scope.label.takeIf { scope == SearchScope.Said },
                type.label.takeIf { scope == SearchScope.Everything && type != SearchType.All },
                sort.label.takeIf { sort != SearchSort.Relevance },
            ) + filterNames
            ).joinToString(" · ")
}

/** An account found by its name. */
@Serializable
class SearchPerson(
    val id: String,
    val twitchId: String?,
    val username: String,
    val displayName: String,
    val avatarUrl: String? = null,
    val karmaPoints: Int,
    val bio: String? = null,
)

/** A Twitch category. [id] is Twitch's identifier. */
@Serializable
class SearchGame(val id: String, val name: String, val clipCount: Int)

sealed class SearchHit(val key: String, val kind: SearchType) {
    class Found(val clip: Clip) : SearchHit("clip ${clip.id}", SearchType.Clips)
    class Person(val person: SearchPerson) : SearchHit("creator ${person.id}", SearchType.Creators)
    class Game(val game: SearchGame) : SearchHit("category ${game.id}", SearchType.Categories)
    class Tag(val tag: ClipTag) : SearchHit("tag ${tag.slug}", SearchType.Tags)
}

/** The API sends null for some empty lists. */
@Serializable
private class SearchResponse(val results: Results, val meta: Meta) {
    @Serializable
    class Results(
        val clips: List<Clip>?,
        val creators: List<SearchPerson>?,
        val twitchCategories: List<SearchGame>?,
        val games: List<SearchGame>?,
        val tags: List<ClipTag>?,
    )

    @Serializable
    class Meta(val totalPages: Int, val totalItems: Int? = null)
}

/**
 * A page of results. When everything is listed, the first page starts with a few creators,
 * categories and tags, and the pages after it are clips.
 */
suspend fun ApiClient.search(request: SearchRequest, page: Int, onTotal: (Int) -> Unit = {}): Page<SearchHit, Int> {
    val type = request.shown
    val query = mutableListOf(
        request.scope.parameter to request.text, "type" to type.parameter, "page" to "$page", "limit" to "20",
    )
    if (request.narrowsClips) {
        if (request.sort != SearchSort.Relevance) query += "sort" to request.sort.name.lowercase()
        request.age.length?.let { query += "date_from" to (Clock.System.now() - it).toString() }
        request.category?.let { query += "twitch_category_id" to it.id }
        request.language?.let { query += "language" to it.id.removePrefix("lang/") }
    }
    val found = get<SearchResponse>("search", *query.toTypedArray())
    found.meta.totalItems?.let(onTotal)
    val results = found.results
    val clips = results.clips.orEmpty().map { SearchHit.Found(it) }
    val creators = results.creators.orEmpty().map { SearchHit.Person(it) }
    val categories = (results.twitchCategories ?: results.games).orEmpty().map { SearchHit.Game(it) }
    val tags = results.tags.orEmpty().map { SearchHit.Tag(it) }
    val hits: List<SearchHit> = when (type) {
        SearchType.All -> if (page == 1) creators.take(5) + categories.take(5) + tags.take(5) + clips else clips
        SearchType.Clips -> clips
        SearchType.Creators -> creators
        SearchType.Categories -> categories
        SearchType.Tags -> tags
    }
    // The page count covers every kind together, so with everything listed the clips can run out first.
    val more = page < found.meta.totalPages && (if (type == SearchType.All) clips else hits).isNotEmpty()
    return Page(hits, if (more) page + 1 else null)
}

/** [type] is "query", "game", "creator" or "tag". */
@Serializable
class Suggestion(val text: String, val type: String) {
    /** The words to search for: tag names come with a prefix like "Game: ". */
    val words get() = if (type == "tag") text.withoutTagPrefix() else text

    val kind
        get() = when (type) {
            "game" -> "Category"
            "creator" -> "Creator"
            "tag" -> "Tag"
            else -> "Search"
        }
}

@Serializable
private class SuggestionResponse(val suggestions: List<Suggestion>?)

@Serializable
private class TrendingResponse(val trendingSearches: List<Trending>?) {
    @Serializable
    class Trending(val query: String)
}

@Serializable
private class HistoryResponse(val searchHistory: List<Past>?) {
    @Serializable
    class Past(val query: String)
}

suspend fun ApiClient.suggestions(text: String): List<Suggestion> =
    get<SuggestionResponse>("search/suggestions", "q" to text).suggestions.orEmpty().distinctBy { it.words.lowercase() }

suspend fun ApiClient.trendingSearches(): List<String> =
    get<TrendingResponse>("search/trending", "days" to "7", "limit" to "10").trendingSearches.orEmpty().map { it.query }

/** The signed-in account's latest searches. The API has no way to clear them. */
suspend fun ApiClient.searchHistory(): List<String> =
    get<HistoryResponse>("search/history", "limit" to "20").searchHistory.orEmpty()
        .map { it.query }.distinct().take(10)

fun SharedPreferences.savedSearches(): List<SearchRequest> {
    val text = getString("saved", null) ?: return emptyList()
    return try {
        json.decodeFromString<List<SearchRequest>>(text)
    } catch (_: SerializationException) {
        emptyList()
    }
}

fun SharedPreferences.saveSearches(searches: List<SearchRequest>) =
    edit { putString("saved", json.encodeToString(searches)) }
