package tv.clpr.app

import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.input.KeyboardType
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

/** Whose smart playlists: the ones someone made, or the platform's scripts that admins run. */
enum class ScriptOwner(val path: String, val noun: String, val title: String) {
    Member("playlist-scripts", "smart playlist", "Smart playlists"),
    Platform("admin/playlist-scripts", "script", "Playlist automation"),
}

enum class ScriptStrategy(val id: String, val title: String, val about: String) {
    Standard("standard", "Standard", "Clip query with sort and timeframe filters"),
    SleeperHits("sleeper_hits", "Sleeper Hits", "Hidden gems, high retention but low view count"),
    ViralVelocity("viral_velocity", "Viral Velocity", "Fastest growing engagement in the last 48 hours"),
    CommunityFavorites("community_favorites", "Community Favorites", "Highest save-to-view ratio among clips"),
    DeepCuts("deep_cuts", "Deep Cuts", "High watch progress and good votes but under the radar"),
    FreshFaces("fresh_faces", "Fresh Faces", "Best clips from new creators with 5 or fewer clips"),
    OnePerCreator("one_per_creator", "One per Creator", "One standout clip per creator for a broader mix"),
    Diversity("diversity_roulette", "Across the Culture", "A creator-first mix spread across live-culture topics"),
    ClipOfTheDay("clip_of_the_day", "Clip of the Day", "The strongest current clip by momentum, views, and freshness"),
    WeekendMix("weekend_mix", "Weekend Mix", "One clip per creator with a soft topic cap"),
    SimilarVibes("similar_vibes", "Similar Vibes", "Clips similar to a seed clip using AI embeddings"),
    CrossGameHits("cross_game_hits", "Cross-Category Hits", "Top clips across multiple specified Twitch categories"),
    Controversial("controversial", "Controversial", "High comment density relative to views"),
    BingeWorthy("binge_worthy", "Binge-Worthy", "Clips from sessions where users watched 3 or more in a row"),
    RisingStars("rising_stars", "Rising Stars", "Creators whose recent performance beats their average"),
    TwitchTopGame("twitch_top_game", "Twitch Top Category", "Import top Twitch clips for a specific category"),
    TwitchTopBroadcaster(
        "twitch_top_broadcaster", "Twitch Top Creator", "Import top Twitch clips for a specific creator channel",
    ),
    TwitchTrending("twitch_trending", "Twitch Trending", "Trending clips from Twitch's current top categories"),
    TwitchDiscovery(
        "twitch_discovery", "Twitch Discovery", "Clips from beyond Twitch's main categories (rank 11 to 20)",
    );

    companion object {
        fun titleOf(id: String) = entries.find { it.id == id }?.title ?: id
    }
}

/** What admins can set beyond everyone else. */
data class ScriptFilters(
    val strategy: String = "standard",
    val gameId: String = "",
    val gameIds: List<String> = emptyList(),
    val broadcasterId: String = "",
    val tag: String = "",
    val excludeTags: List<String> = emptyList(),
    val language: String = "",
    val minVoteScore: Int? = null,
    val minViewCount: Int? = null,
    val excludeNsfw: Boolean = true,
    val top10KStreamers: Boolean = false,
    val seedClipId: String? = null,
) : java.io.Serializable {
    /** An empty text is left out: the API would keep it and then match no clips. An empty list clears one. */
    fun body() = buildJsonObject {
        put("strategy", strategy)
        if (gameId.isNotBlank()) put("game_id", gameId.trim())
        putJsonArray("game_ids") { gameIds.forEach { add(it) } }
        if (broadcasterId.isNotBlank()) put("broadcaster_id", broadcasterId.trim())
        if (tag.isNotBlank()) put("tag", tag.trim())
        putJsonArray("exclude_tags") { excludeTags.forEach { add(it) } }
        if (language.isNotBlank()) put("language", language.trim())
        minVoteScore?.let { put("min_vote_score", it) }
        minViewCount?.let { put("min_view_count", it) }
        put("exclude_nsfw", excludeNsfw)
        put("top_10k_streamers", top10KStreamers)
        seedClipId?.let { put("seed_clip_id", it) }
    }
}

private val plain = KeyboardOptions(autoCorrectEnabled = false)

/** The admin's part of the smart playlist form. */
@Composable
fun ScriptFilterFields(filters: ScriptFilters, isNew: Boolean, onChange: (ScriptFilters) -> Unit) {
    val session = LocalSession.current
    var isChoosingSeed by rememberSaveable { mutableStateOf(false) }
    var seedTitle by rememberSaveable { mutableStateOf<String?>(null) }
    FormHeading("Filters")
    when (filters.strategy) {
        "similar_vibes" -> {
            SecondaryButton(if (filters.seedClipId == null) "Choose seed clip" else "Change seed clip") {
                isChoosingSeed = true
            }
            if (filters.seedClipId != null) {
                Text(seedTitle ?: "A seed clip is set.", color = Theme.textPrimary, style = Theme.body)
            }
        }
        "cross_game_hits" -> ListField("Twitch category IDs, comma separated", filters.gameIds) {
            onChange(filters.copy(gameIds = it))
        }
        "twitch_top_game" -> FormField(
            "Twitch category ID", filters.gameId, { onChange(filters.copy(gameId = it)) }, limit = 50, keyboard = plain,
        )
        "twitch_top_broadcaster" -> FormField(
            "Creator channel ID", filters.broadcasterId, { onChange(filters.copy(broadcasterId = it)) }, limit = 50,
            keyboard = plain,
        )
    }
    FormField("Tag (optional)", filters.tag, { onChange(filters.copy(tag = it)) }, limit = 100, keyboard = plain)
    ListField("Excluded tags, comma separated", filters.excludeTags) { onChange(filters.copy(excludeTags = it)) }
    FormField(
        "Language code (optional)", filters.language, { onChange(filters.copy(language = it)) }, limit = 10,
        keyboard = plain,
    )
    NumberField("Minimum vote score", filters.minVoteScore) { onChange(filters.copy(minVoteScore = it)) }
    NumberField("Minimum views", filters.minViewCount) { onChange(filters.copy(minViewCount = it)) }
    SwitchRow("Leave out mature clips", null, filters.excludeNsfw) { onChange(filters.copy(excludeNsfw = it)) }
    SwitchRow("Top 10K creators only", null, filters.top10KStreamers) { onChange(filters.copy(top10KStreamers = it)) }
    if (!isNew) {
        Text(
            "A saved tag, language, ID or minimum can be changed but not emptied. To drop one, make a new script.",
            color = Theme.textSecondary, style = Theme.body,
        )
    }
    if (isChoosingSeed) {
        ClipPicker("Choose seed clip", session.api, { isChoosingSeed = false }) {
            onChange(filters.copy(seedClipId = it.id))
            seedTitle = it.title
        }
    }
}

/** Words separated by commas. Keeps what was typed while it's being typed. */
@Composable
private fun ListField(title: String, values: List<String>, onChange: (List<String>) -> Unit) {
    var text by rememberSaveable { mutableStateOf(values.joinToString(", ")) }
    FormField(
        title, text,
        {
            text = it
            onChange(it.split(",").map(String::trim).filter(String::isNotEmpty))
        },
        limit = 500, keyboard = plain,
    )
}

@Composable
private fun NumberField(title: String, value: Int?, onChange: (Int?) -> Unit) {
    FormField(
        "$title (optional)", value?.toString().orEmpty(), { onChange(it.filter(Char::isDigit).toIntOrNull()) },
        limit = 9, keyboard = KeyboardOptions(keyboardType = KeyboardType.Number),
    )
}
