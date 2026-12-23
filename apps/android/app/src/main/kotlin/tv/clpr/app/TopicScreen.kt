package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/** A Twitch category that a topic's clips come from. */
@Serializable
class TopicGame(val twitchGameId: String, val name: String, val clipCount: Int) {
    val collection get() = ClipCollection(ClipCollection.Kind.Category, twitchGameId, name)
}

@Serializable
private class TopicGames(val games: List<TopicGame>?)

suspend fun ApiClient.topicClips(
    slug: String, sort: CategorySort, timeframe: FeedChoice.Timeframe, page: Int,
): Page<Clip, Int> {
    val query = mutableListOf("sort" to sort.name.lowercase(), "page" to "$page", "limit" to "25")
    if (sort.usesTimeframe) query += "timeframe" to timeframe.name.lowercase()
    val found = get<TopicClips>("categories/$slug/clips", *query.toTypedArray())
    return Page(found.clips.orEmpty(), if (found.hasMore) page + 1 else null)
}

suspend fun ApiClient.topicGames(slug: String): List<TopicGame> =
    get<TopicGames>("categories/$slug/games", "limit" to "10").games.orEmpty()

/** The clips don't need these, so the page does without them if they can't be read. */
class TopicModel(slug: String, api: ApiClient) : ViewModel() {
    var related by mutableStateOf(emptyList<TopicGame>())
        private set

    init {
        viewModelScope.launch {
            try {
                related = api.topicGames(slug)
            } catch (_: ApiError) {
            }
        }
    }
}

/** A topic's clips, and the categories they come from. */
@Composable
fun TopicScreen(
    slug: String,
    name: String,
    api: ApiClient,
    onBack: () -> Unit,
    onCategory: (ClipCollection) -> Unit,
    onOpen: (Clip) -> Unit,
) = Screen(name, onBack) { modifier ->
    val model = viewModel { TopicModel(slug, api) }
    var sort by rememberSaveable { mutableStateOf(CategorySort.Hot) }
    var timeframe by rememberSaveable { mutableStateOf(FeedChoice.Timeframe.All) }
    val chosenSort = sort
    val chosenTime = timeframe
    val clips = viewModel(key = "$chosenSort $chosenTime") {
        PagedListModel(Clip::id) { page: Int? -> api.topicClips(slug, chosenSort, chosenTime, page ?: 1) }
    }
    key(clips) {
        ClipList(
            clips, ListCopy("clips", "No clips here", "$name has no public clips right now."), modifier, onOpen,
            header = {
                Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
                    Text(name, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                    if (model.related.isNotEmpty()) {
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                "Related categories", Modifier.semantics { heading() }, Theme.textSecondary,
                                style = Theme.body,
                            )
                            FlowRow(Modifier.fillMaxWidth(), Arrangement.spacedBy(4.dp)) {
                                model.related.forEach { game ->
                                    TextButton({ onCategory(game.collection) }, Modifier.heightIn(min = 48.dp)) {
                                        Text("${game.name} · ${count(game.clipCount, "clip")}", color = Theme.link, style = Theme.title)
                                    }
                                }
                            }
                        }
                    }
                    ClipSortMenu(sort, timeframe, { sort = it }, { timeframe = it })
                }
            },
        )
    }
}
