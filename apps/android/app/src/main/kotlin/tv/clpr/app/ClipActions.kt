package tv.clpr.app

import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import java.util.UUID
import kotlin.math.max
import kotlin.math.min
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * What someone can do with a clip, under its title. [update] changes the clip on screen.
 * [subject] is the clip's title on a list, where the same buttons repeat down the screen.
 */
@Composable
fun ClipActions(clip: Clip, subject: String? = null, update: ((Clip) -> Clip) -> Unit) {
    val session = LocalSession.current
    val context = LocalContext.current
    val shown = session.current(clip)
    val isSaved = shown.isFavorited == true
    fun label(action: String) = if (subject == null) action else "$action, $subject"
    FlowRow(Modifier.intoMargins().fillMaxWidth(), Arrangement.SpaceBetween) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            VoteButton(shown, 1, label("Vote up"), update)
            Count(shown.voteScore)
            VoteButton(shown, -1, label("Vote down"), update)
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            ActionButton(
                label(if (isSaved) "Remove from saved clips" else "Save clip"),
                if (isSaved) R.drawable.ic_bookmark_filled else R.drawable.ic_bookmark,
                Modifier.semantics { shown.favoriteCount?.let { stateDescription = counted(it, "save") } },
            ) { session.save(shown, !isSaved, update) }
            shown.favoriteCount?.let { Count(it) }
            MenuButton(label("Watch later"), R.drawable.ic_watch_later) { WatchLaterItems(shown, it) }
            ActionButton(label("Share clip"), R.drawable.ic_share) { context.share(Website.clip(clip.id)) }
        }
    }
}

/** Spoken by the button beside it. */
@Composable
private fun Count(value: Int) {
    Text(compact(value), Modifier.clearAndSetSemantics {}, Theme.textSecondary, style = Theme.data)
}

@Composable
private fun VoteButton(clip: Clip, choice: Int, label: String, update: ((Clip) -> Clip) -> Unit) {
    val session = LocalSession.current
    val isChosen = clip.userVote == choice
    val next = if (isChosen) 0 else choice
    ActionButton(
        label,
        if (isChosen) R.drawable.ic_vote_filled else R.drawable.ic_vote,
        Modifier.rotate(if (choice > 0) 0f else 180f).semantics {
            selected = isChosen
            stateDescription = clip.pointsText
        },
    ) {
        session.perform("vote", "Couldn't count your vote.") {
            val before = session.current(clip)
            fun put(change: (Clip) -> Clip) {
                session.keep(change(session.current(clip)))
                update(change)
            }
            put { it.copy(voteScore = before.voteScore + next - (before.userVote ?: 0), userVote = next) }
            val result = try {
                session.api.vote(next, clip.id)
            } catch (error: ApiError) {
                put { it.copy(voteScore = before.voteScore, userVote = before.userVote) }
                throw error
            }
            put { it.copy(voteScore = result.voteScore, userVote = result.userVote) }
        }
    }
}

/** A picture that opens a menu of [items]. */
@Composable
fun MenuButton(label: String, @DrawableRes icon: Int, items: @Composable (close: () -> Unit) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        ActionButton(label, icon) { isOpen = true }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) { items { isOpen = false } }
    }
}

/** Ways to watch a clip later. */
@Composable
private fun WatchLaterItems(clip: Clip, close: () -> Unit) {
    val session = LocalSession.current
    fun queue(first: Boolean) {
        close()
        session.perform("keep a queue", "Couldn't add the clip to your queue.") {
            session.api.addToQueue(clip.id, first)
            session.changed(LibraryPart.Queue)
            session.show(if (first) "Playing next in your queue." else "Added to your queue.")
        }
    }
    MenuItem("Play next") { queue(first = true) }
    MenuItem("Add to queue") { queue(first = false) }
    MenuItem("Add to playlist") {
        close()
        session.perform("add clips to a playlist", "") { session.clipToAdd = clip }
    }
}

/** The menu for holding a clip in a list. */
@Composable
fun ClipMenu(clip: Clip, close: () -> Unit) {
    val session = LocalSession.current
    val context = LocalContext.current
    val isSaved = session.current(clip).isFavorited == true
    MenuItem(if (isSaved) "Remove from saved clips" else "Save clip") {
        close()
        session.save(clip, !isSaved)
    }
    WatchLaterItems(clip, close)
    MenuItem("Share clip") {
        close()
        context.share(Website.clip(clip.id))
    }
}

/** Calls [update] at once, and again to put things back if the request fails. */
private fun Session.save(clip: Clip, isSaved: Boolean, update: ((Clip) -> Clip) -> Unit = {}) =
    perform("save clips", if (isSaved) "Couldn't save the clip." else "Couldn't remove the clip.") {
        val before = current(clip)
        fun put(saved: Boolean?, saves: Int?) {
            val change = { it: Clip -> it.copy(isFavorited = saved, favoriteCount = saves) }
            keep(change(current(clip)))
            update(change)
        }
        val step = if ((before.isFavorited == true) == isSaved) 0 else if (isSaved) 1 else -1
        put(isSaved, before.favoriteCount?.let { max(0, it + step) })
        try {
            api.save(clip.id, isSaved)
        } catch (error: ApiError) {
            put(before.isFavorited, before.favoriteCount)
            throw error
        }
        changed(LibraryPart.Saved)
        show(if (isSaved) "Saved to your library." else "Removed from your saved clips.")
    }

/**
 * Adds [clip] to the watch history once its length has passed, or sooner if the caller is
 * cancelled. Twitch's player doesn't say how far it got, so this counts the time it was open.
 */
suspend fun Session.recordWatching(clip: Clip) {
    if (!isSignedIn) return
    val length = max(1, (clip.duration ?: 30.0).toInt())
    val start = TimeSource.Monotonic.markNow()
    try {
        delay(length.seconds)
    } finally {
        val seconds = min(length, start.elapsedNow().inWholeSeconds.toInt())
        send {
            api.recordWatching(clip.id, seconds, length)
            changed(LibraryPart.History)
        }
    }
}

@Serializable
class VoteResult(val voteScore: Int, val userVote: Int?)

/** [choice] is 1, -1, or 0 to take a vote back. */
suspend fun ApiClient.vote(choice: Int, clipId: String): VoteResult =
    send<Envelope<VoteResult>>(Method.POST, "clips/$clipId/vote", buildJsonObject { put("vote", choice) }).data

suspend fun ApiClient.save(clipId: String, isSaved: Boolean) {
    text(if (isSaved) Method.POST else Method.DELETE, "clips/$clipId/favorite")
}

suspend fun ApiClient.addToQueue(clipId: String, first: Boolean) {
    text(
        Method.POST, "queue",
        buildJsonObject {
            put("clip_id", clipId)
            put("at_end", !first)
        },
    )
}

suspend fun ApiClient.recordWatching(clipId: String, seconds: Int, length: Int) {
    text(
        Method.POST, "watch-history",
        buildJsonObject {
            put("clip_id", clipId)
            put("progress_seconds", seconds)
            put("duration_seconds", length)
            put("session_id", "app_${UUID.randomUUID()}")
        },
    )
}
