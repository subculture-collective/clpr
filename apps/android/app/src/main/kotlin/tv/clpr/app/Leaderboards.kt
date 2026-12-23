package tv.clpr.app

import androidx.annotation.Keep
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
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
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable

/** The website's three rankings. */
@Keep
enum class Board(val label: String, val emptyAdvice: String) {
    Karma("Uppies", "Uppies rankings fill in as people vote on clips and comments."),
    Engagement("Engagement", "Engagement rankings fill in as people vote, comment and submit clips."),
    Creators("Creators", "Creator rankings fill in as their clips get votes and comments on clpr."),
}

/** One place in a ranking: a person with a [username], or a creator with a [broadcasterId]. */
class Ranked(
    val rank: Int,
    val name: String,
    val detail: String,
    val username: String? = null,
    val broadcasterId: String? = null,
)

@Serializable
private class Leaderboard(val entries: List<Entry>?) {
    @Serializable
    class Entry(val rank: Int, val username: String, val displayName: String, val score: Int)
}

@Serializable
private class BroadcasterRanking(
    val broadcasterId: String,
    val broadcasterName: String,
    val totalClips: Int,
    val totalComments: Int,
    val followerCount: Int,
    val engagementScore: Double,
)

/** The API lists everyone, so only those with points are ranked. */
suspend fun ApiClient.ranking(board: Board, page: Int): Page<Ranked, Int> {
    if (board == Board.Creators) {
        val found = get<Envelope<List<BroadcasterRanking>?>>("broadcasters/rankings", "limit" to "100").data.orEmpty()
        val ranked = found.filter { it.engagementScore > 0 }.mapIndexed { index, it ->
            val detail = listOf(
                count(it.totalClips, "clip"), count(it.totalComments, "comment"), count(it.followerCount, "follower"),
            ).joinToString(" · ")
            Ranked(index + 1, it.broadcasterName, detail, broadcasterId = it.broadcasterId)
        }
        return Page(ranked, null)
    }
    val entries = get<Leaderboard>("leaderboards/${board.name.lowercase()}", "page" to "$page", "limit" to "50")
        .entries.orEmpty()
    val unit = if (board == Board.Karma) "uppie" else "point"
    val ranked = entries.filter { it.score > 0 }
        .map { Ranked(it.rank, it.displayName, count(it.score, unit), username = it.username) }
    // Entries come in order of score, so one without points means the rest have none.
    return Page(ranked, if (entries.size == 50 && ranked.size == entries.size) page + 1 else null)
}

@Composable
fun Leaderboards(api: ApiClient, modifier: Modifier, onOpen: (Any) -> Unit) {
    var board by rememberSaveable { mutableStateOf(Board.Karma) }
    val uriHandler = LocalUriHandler.current
    Column(modifier) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(16.dp, 8.dp)) {
            Board.entries.forEach {
                SegmentedButton(it == board, { board = it }, RectangleShape, icon = {}) { Text(it.label, style = Theme.body) }
            }
        }
        val chosen = board
        val model = viewModel(key = chosen.name) {
            PagedListModel({ "${it.rank} ${it.name}" }) { page: Int? -> api.ranking(chosen, page ?: 1) }
        }
        key(model) {
            PagedList(model, ListCopy("rankings", "No rankings yet", chosen.emptyAdvice)) { _, entry ->
                LinkRow(entry.name, entry.detail, entry.rank) {
                    val id = entry.broadcasterId
                    if (id != null) onOpen(ClipCollection(ClipCollection.Kind.Creator, id, entry.name))
                    else uriHandler.openUri(profileUrl(entry.username.orEmpty()))
                }
            }
        }
    }
}
