package tv.clpr.app

import androidx.annotation.Keep
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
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

@Serializable
data class CategoryDetail(
    val id: String,
    val twitchGameId: String,
    val clipCount: Int,
    val followerCount: Int,
    val isFollowing: Boolean,
)

@Serializable
private class CategoryDetailResponse(val game: CategoryDetail)

@Keep
enum class CategorySort(val label: String) { Hot("Hot"), New("Newest"), Top("Top rated"), Rising("Rising") }

val CategorySort.usesTimeframe get() = this == CategorySort.Top || this == CategorySort.Rising

/** Null when the API can't say anything about this category. */
suspend fun ApiClient.category(twitchId: String): CategoryDetail? {
    try {
        return get<CategoryDetailResponse>("games/$twitchId").game
    } catch (error: ApiError.Server) {
        if (error.status != 404) throw error
    }
    // The API can't look a category up by its Twitch number, so find its own
    // identifier in the list of busy categories first.
    var page: Int? = 1
    while (page != null && page <= 3) {
        val list = categories(page)
        list.items.find { it.twitchGameId == twitchId }?.let { return get<CategoryDetailResponse>("games/${it.id}").game }
        page = list.next
    }
    return null
}

suspend fun ApiClient.categoryClips(
    twitchId: String, sort: CategorySort, timeframe: FeedChoice.Timeframe, page: Int,
): Page<Clip, Int> {
    val query = mutableListOf(
        "twitch_category_id" to twitchId, "sort" to sort.name.lowercase(), "page" to "$page", "limit" to "25",
    )
    if (sort.usesTimeframe) query += "timeframe" to timeframe.name.lowercase()
    val found = get<ClipResponse>("clips", *query.toTypedArray())
    return Page(found.data, if (found.meta.hasNext) page + 1 else null)
}

suspend fun ApiClient.followCategory(twitchId: String, follows: Boolean) {
    text(if (follows) Method.POST else Method.DELETE, "games/$twitchId/follow")
}

/** Without the details, the page still offers to follow. */
class CategoryModel(twitchId: String, api: ApiClient) : ViewModel() {
    var detail by mutableStateOf<CategoryDetail?>(null)
        private set
    var isFollowing by mutableStateOf(false)
        private set

    init {
        viewModelScope.launch {
            try {
                detail = api.category(twitchId)
                isFollowing = detail?.isFollowing == true
            } catch (_: ApiError) {
            }
        }
    }

    fun show(follows: Boolean) {
        if (follows != isFollowing) detail = detail?.let { it.copy(followerCount = it.followerCount + if (follows) 1 else -1) }
        isFollowing = follows
    }
}

/** A Twitch category: follow it, and see its clips. */
@Composable
fun CategoryScreen(twitchId: String, name: String, api: ApiClient, onBack: () -> Unit, onOpen: (Clip) -> Unit) =
    Screen(name, onBack) { modifier ->
        val model = viewModel { CategoryModel(twitchId, api) }
        var sort by rememberSaveable { mutableStateOf(CategorySort.Hot) }
        var timeframe by rememberSaveable { mutableStateOf(FeedChoice.Timeframe.Day) }
        val chosenSort = sort
        val chosenTime = timeframe
        val clips = viewModel(key = "$chosenSort $chosenTime") {
            PagedListModel(Clip::id) { page: Int? -> api.categoryClips(twitchId, chosenSort, chosenTime, page ?: 1) }
        }
        key(clips) {
            ClipList(
                clips, ListCopy("clips", "No clips here", "$name has no public clips right now."), modifier, onOpen,
                header = {
                    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
                        Text(name, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                        model.detail?.let {
                            Text(
                                "${count(it.followerCount, "follower")} · ${count(it.clipCount, "clip")}",
                                color = Theme.textTertiary, style = Theme.data,
                            )
                        }
                        FollowButton(name, model.isFollowing, model::show) { api.followCategory(twitchId, it) }
                        ClipSortMenu(sort, timeframe, { sort = it }, { timeframe = it })
                    }
                },
            )
        }
    }

/** How to order a page's clips, and over what time where the order is about one. */
@Composable
fun ClipSortMenu(
    sort: CategorySort,
    timeframe: FeedChoice.Timeframe,
    onSort: (CategorySort) -> Unit,
    onTimeframe: (FeedChoice.Timeframe) -> Unit,
) = SortMenu(
    if (sort.usesTimeframe) "${sort.label} · ${timeframe.label}" else sort.label,
    listOfNotNull(
        CategorySort.entries.map { MenuChoice(it.label, it == sort) { onSort(it) } },
        FeedChoice.Timeframe.entries.map { MenuChoice(it.label, it == timeframe) { onTimeframe(it) } }
            .takeIf { sort.usesTimeframe },
    ),
)
