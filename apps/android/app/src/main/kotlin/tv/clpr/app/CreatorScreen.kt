package tv.clpr.app

import androidx.annotation.Keep
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.NumberFormat
import kotlin.time.Clock
import kotlin.time.Instant
import kotlinx.serialization.Serializable

@Serializable
data class CreatorProfile(
    val broadcasterId: String,
    val displayName: String,
    val avatarUrl: String?,
    val bio: String?,
    val twitchUrl: String?,
    val totalClips: Int,
    val followerCount: Int,
    val totalViews: Long,
    val isFollowing: Boolean,
    val avgVoteScore: Double? = null,
) {
    fun following(follows: Boolean) =
        if (follows == isFollowing) this else copy(isFollowing = follows, followerCount = followerCount + if (follows) 1 else -1)
}

@Serializable
class LiveStatus(
    val isLive: Boolean,
    val streamTitle: String?,
    val gameName: String?,
    val viewerCount: Int,
    val startedAt: Instant?,
) {
    /** "Live now · 1,200 viewers · 2 hr, 5 min". */
    fun summary(now: Instant = Clock.System.now()): String {
        val viewers = "${NumberFormat.getIntegerInstance().format(viewerCount)} viewer${if (viewerCount == 1) "" else "s"}"
        val elapsed = startedAt?.takeIf { now > it }?.let { started ->
            (now - started).toComponents { hours, minutes, _, _ ->
                listOfNotNull("$hours hr".takeIf { hours > 0 }, "$minutes min").joinToString(", ")
            }
        }
        return listOfNotNull("Live now", viewers, elapsed).joinToString(" · ")
    }
}

@Keep
enum class CreatorSort { Recent, Popular, Trending }

@Serializable
private class CreatorClips(val data: List<Clip>?, val meta: Meta) {
    @Serializable
    class Meta(val totalPages: Int)
}

/** Where a creator ranks among the first hundred by engagement. */
data class CreatorStanding(val rank: Int, val engagementScore: Double)

@Serializable
private class RankedCreator(val broadcasterId: String, val engagementScore: Double)

suspend fun ApiClient.standing(creatorId: String): CreatorStanding? {
    val found = get<Envelope<List<RankedCreator>?>>("broadcasters/rankings", "limit" to "100").data.orEmpty()
    val index = found.indexOfFirst { it.broadcasterId == creatorId }
    return if (index < 0) null else CreatorStanding(index + 1, found[index].engagementScore)
}

suspend fun ApiClient.creator(id: String): CreatorProfile = get("broadcasters/$id")

suspend fun ApiClient.liveStatus(id: String): LiveStatus = get("broadcasters/$id/live-status")

suspend fun ApiClient.creatorClips(id: String, sort: CreatorSort, page: Int): Page<Clip, Int> {
    val found = get<CreatorClips>(
        "broadcasters/$id/clips", "sort" to sort.name.lowercase(), "page" to "$page", "limit" to "20",
    )
    return Page(found.data.orEmpty(), if (page < found.meta.totalPages) page + 1 else null)
}

suspend fun ApiClient.followCreator(id: String, follows: Boolean) {
    text(if (follows) Method.POST else Method.DELETE, "broadcasters/$id/follow")
}

/** A creator's channel: who they are, whether they're live, and their clips. */
@Composable
fun CreatorScreen(
    id: String,
    name: String,
    api: ApiClient,
    onBack: () -> Unit,
    onOpen: (Clip) -> Unit,
    onCountdown: (CountdownRoute) -> Unit,
    actions: @Composable RowScope.() -> Unit,
) {
    val profile = viewModel(key = "profile") { LoadedModel { api.creator(id) } }
    Screen(profile.value?.displayName ?: name, onBack, actions) { modifier ->
        // A creator whose status can't be read is shown as not live.
        val live = viewModel(key = "live") { LoadedModel { api.liveStatus(id) } }
        // Both are extra; the page is complete without them.
        val standing = viewModel(key = "standing") { LoadedModel { api.standing(id) ?: CreatorStanding(0, 0.0) } }
        val placements = viewModel(key = "placements") { LoadedModel { api.countdownFeatures("broadcaster_id" to id) } }
        var sort by rememberSaveable { mutableStateOf(CreatorSort.Recent) }
        Loaded(profile, "creators", modifier) { creator ->
            val chosen = sort
            val clips = viewModel(key = chosen.name) {
                PagedListModel(Clip::id) { page: Int? -> api.creatorClips(id, chosen, page ?: 1) }
            }
            key(clips) {
                ClipList(
                    clips, ListCopy("clips", "No clips yet", "${creator.displayName} has no public clips right now."), onOpen = onOpen,
                    header = {
                        CreatorHeader(
                            creator, live.value, standing.value?.takeIf { it.rank > 0 }, sort, { sort = it },
                            { CountdownFeatures(placements.value.orEmpty(), onCountdown) },
                        ) { follows ->
                            profile.value = profile.value?.following(follows)
                        }
                    },
                )
            }
        }
    }
}

@Composable
private fun CreatorHeader(
    creator: CreatorProfile,
    live: LiveStatus?,
    standing: CreatorStanding?,
    sort: CreatorSort,
    onSort: (CreatorSort) -> Unit,
    placements: @Composable () -> Unit,
    showFollowing: (Boolean) -> Unit,
) {
    val api = LocalSession.current.api
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Avatar(creator.avatarUrl, creator.displayName, 64.dp)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(creator.displayName, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                Text(
                    listOf(
                        count(creator.followerCount, "follower"), count(creator.totalClips, "clip"),
                        count(creator.totalViews, "view"),
                    ).joinToString(" · "),
                    color = Theme.textTertiary, style = Theme.data,
                )
                val scores = scores(creator, standing)
                if (scores.isNotEmpty()) Text(scores, color = Theme.textTertiary, style = Theme.data)
            }
        }
        if (live?.isLive == true) LiveRow(live, creator.twitchUrl)
        creator.bio?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
        FollowButton(creator.displayName, creator.isFollowing, showFollowing) { api.followCreator(creator.broadcasterId, it) }
        creator.twitchUrl?.let { WebButton("View on Twitch", it) }
        placements()
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            CreatorSort.entries.forEach {
                SegmentedButton(it == sort, { onSort(it) }, RectangleShape, icon = {}) { Text(it.name, style = Theme.body) }
            }
        }
    }
}

private fun scores(creator: CreatorProfile, standing: CreatorStanding?): String {
    val oneDecimal = NumberFormat.getInstance().apply { maximumFractionDigits = 1 }
    return listOfNotNull(
        creator.avgVoteScore?.let { "Average score %.1f".format(it) },
        standing?.let { "Engagement score ${oneDecimal.format(it.engagementScore)}" },
        standing?.let { "Rank #${it.rank}" },
    ).joinToString(" · ")
}

@Composable
private fun LiveRow(live: LiveStatus, channel: String?) {
    val uriHandler = LocalUriHandler.current
    val opens = if (channel == null) Modifier else Modifier.clickable(onClickLabel = "Open Twitch") { uriHandler.openUri(channel) }
    Column(
        Modifier.fillMaxWidth().background(Theme.surface).then(opens).heightIn(min = 48.dp).padding(12.dp),
        Arrangement.spacedBy(4.dp),
    ) {
        Text(live.summary(), color = Theme.warning, style = Theme.title)
        val playing = listOfNotNull(live.streamTitle, live.gameName).filter { it.isNotEmpty() }.joinToString(" · ")
        if (playing.isNotEmpty()) Text(playing, color = Theme.textSecondary, style = Theme.body)
    }
}

/** The clips that one person made. */
@Composable
fun ClippedByScreen(collection: ClipCollection, api: ApiClient, onBack: () -> Unit, onOpen: (Clip) -> Unit) =
    Screen(collection.title, onBack) { modifier ->
        ClipList(
            viewModel { PagedListModel(Clip::id) { page: Int? -> api.clips(collection, page ?: 1) } },
            ListCopy("clips", "No clips here", "No clips from this creator yet."), modifier, onOpen,
            header = {
                Text(
                    "Clips made by ${collection.title}", Modifier.padding(16.dp).semantics { heading() },
                    Theme.textPrimary, style = Theme.title,
                )
            },
        )
    }
