package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable

/**
 * A set of clips someone put together, which can be followed and bookmarked.
 * The website calls these collections; the API calls them discovery lists.
 */
@Serializable
data class DiscoveryList(
    val id: String,
    val name: String,
    val description: String?,
    val clipCount: Int,
    val followerCount: Int,
    val isFollowing: Boolean,
    val isBookmarked: Boolean,
    val previewClips: List<Playlist.Preview>?,
) {
    val image get() = previewClips?.firstOrNull { !it.isNsfw && it.thumbnailUrl != null }?.thumbnailUrl

    fun following(follows: Boolean) =
        if (follows == isFollowing) this else copy(isFollowing = follows, followerCount = followerCount + if (follows) 1 else -1)
}

@Serializable
private class ListClips(val clips: List<Clip>?, val hasMore: Boolean)

suspend fun ApiClient.discoveryLists(offset: Int): Page<DiscoveryList, Int> {
    val lists = get<List<DiscoveryList>?>("discovery-lists", "limit" to "20", "offset" to "$offset").orEmpty()
    return Page(lists, if (lists.size == 20) offset + lists.size else null)
}

suspend fun ApiClient.discoveryList(id: String): DiscoveryList = get("discovery-lists/$id")

suspend fun ApiClient.listClips(id: String, offset: Int): Page<Clip, Int> {
    val found = get<ListClips>("discovery-lists/$id/clips", "limit" to "20", "offset" to "$offset")
    val clips = found.clips.orEmpty()
    return Page(clips, if (found.hasMore) offset + clips.size else null)
}

suspend fun ApiClient.followList(id: String, follows: Boolean) {
    text(if (follows) Method.POST else Method.DELETE, "discovery-lists/$id/follow")
}

suspend fun ApiClient.bookmarkList(id: String, bookmarks: Boolean) {
    text(if (bookmarks) Method.POST else Method.DELETE, "discovery-lists/$id/bookmark")
}

@Composable
fun CollectionsList(api: ApiClient, modifier: Modifier, onOpen: (CollectionRoute) -> Unit) = PagedList(
    viewModel { PagedListModel(DiscoveryList::id) { offset: Int? -> api.discoveryLists(offset ?: 0) } },
    ListCopy("collections", "No collections yet", "Check back later."), modifier,
) { _, list ->
    LinkRow(
        list.name,
        listOfNotNull(count(list.clipCount, "clip"), list.description).joinToString(" · "),
        image = RowImage(list.image),
    ) { onOpen(CollectionRoute(list.id, list.name)) }
}

@Composable
fun CollectionScreen(id: String, name: String, api: ApiClient, onBack: () -> Unit, onOpen: (Clip) -> Unit) {
    val model = viewModel { LoadedModel { api.discoveryList(id) } }
    Screen(model.value?.name ?: name, onBack) { modifier ->
        val clips = viewModel { PagedListModel(Clip::id) { offset: Int? -> api.listClips(id, offset ?: 0) } }
        Loaded(model, "collections", modifier) { list ->
            ClipList(
                clips, ListCopy("clips", "No clips here", "This collection has no public clips right now."),
                onOpen = onOpen,
                header = {
                    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
                        Text(list.name, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                        list.description?.takeIf { it.isNotEmpty() }?.let {
                            Text(it, color = Theme.textSecondary, style = Theme.body)
                        }
                        Text(
                            "${count(list.clipCount, "clip")} · ${count(list.followerCount, "follower")}",
                            color = Theme.textTertiary, style = Theme.data,
                        )
                        FollowButton(list.name, list.isFollowing, { model.value = model.value?.following(it) }) {
                            api.followList(id, it)
                        }
                        ToggleButton(
                            list.isBookmarked, "Bookmark" to "Remove bookmark",
                            "bookmark this collection" to "remove this bookmark",
                            { model.value = model.value?.copy(isBookmarked = it) },
                        ) { api.bookmarkList(id, it) }
                    }
                },
            )
        }
    }
}
