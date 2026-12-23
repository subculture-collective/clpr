package tv.clpr.app

import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.math.ceil
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable

/**
 * Plays the clips of [playlistId], of the countdown "day/series" or of [room], or of the queue
 * without any of them, from [start].
 */
@Serializable
data class PlaybackRoute(
    val title: String, val playlistId: String?, val start: Int, val countdown: String? = null, val room: String? = null,
)

data class PlaybackEntry(val clip: Clip, val queueItem: String? = null)

private suspend fun ApiClient.entries(route: PlaybackRoute): List<PlaybackEntry> = when {
    route.countdown != null ->
        countdownClips(route.countdown.substringBefore('/'), route.countdown.substringAfter('/')).map { PlaybackEntry(it) }
    route.playlistId != null -> playlist(route.playlistId).clips.orEmpty().map { PlaybackEntry(it) }
    route.room != null -> clipRoom(route.room).approved.mapNotNull { it.clip }.map { PlaybackEntry(it) }
    else -> queue().map { PlaybackEntry(it.clip, it.id) }
}

/**
 * The countdown's clips in the order they're counted down. A countdown names them without
 * enough to play one, so each is asked for. Removed ones are left out.
 */
suspend fun ApiClient.countdownClips(day: String, series: String): List<Clip> = coroutineScope {
    countdown(day, series).clips.sortedByDescending(CountdownClip::position).map { entry ->
        async {
            try {
                clip(entry.clipId)
            } catch (error: ApiError) {
                if (!error.isMissing) throw error
                null
            }
        }
    }.awaitAll().filterNotNull()
}

/** [lineup] is what the list had. Without it, as after Android ended the app, the clips load again. */
@Composable
fun PlaybackScreen(route: PlaybackRoute, lineup: () -> List<PlaybackEntry>?, nav: Navigator) {
    val loaded = viewModel { LoadedModel(lineup()) { nav.api.entries(route) } }
    val clips = loaded.value
    when {
        clips == null -> Screen(route.title, nav::back) { Loaded(loaded, "clips", it) {} }
        clips.isEmpty() -> Screen(route.title, nav::back) { Column(it) { Message("Nothing to play", "These clips are gone.") } }
        else -> {
            val session = LocalSession.current
            Player(route.title, viewModel { PlaybackModel(clips, route.start.coerceIn(clips.indices), session) }, nav)
        }
    }
}

/**
 * Clips to play in order. Twitch's player can't say when a clip ends, so the next one starts once
 * the clip's length and a few seconds to load it have passed. An uploaded clip does say.
 */
class PlaybackModel(initial: List<PlaybackEntry>, start: Int, private val session: Session) : ViewModel() {
    var entries by mutableStateOf(initial)
        private set
    var index by mutableIntStateOf(start)
        private set
    var secondsLeft by mutableIntStateOf(length(initial[start].clip))
        private set
    var isPlaying by mutableStateOf(true)
        private set
    var showsPlayer by mutableStateOf(false)
    var isPaused by mutableStateOf(false)
    val clip get() = entries[index].clip
    var isShuffled by mutableStateOf(false)
    var loops by mutableStateOf(false)

    /** Shuffle and loop keep going after the last clip. */
    val hasNext get() = entries.size > 1 && (isShuffled || loops || index + 1 < entries.size)
    val isCounting get() = showsPlayer && !isPaused && clip.player == Clip.Player.Twitch

    /** Changes the clip at [place], wherever playback is by then. */
    fun update(place: Int, change: (Clip) -> Clip) {
        entries = entries.mapIndexed { index, entry -> if (index == place) entry.copy(clip = change(entry.clip)) else entry }
    }

    /** The clip starts from its beginning again after something covered it. */
    fun changePlaying(playing: Boolean) {
        if (playing && !isPlaying) secondsLeft = length(clip)
        isPlaying = playing
    }

    fun playNext() {
        val next = if (isShuffled) (entries.indices - index).random() else (index + 1) % entries.size
        markPlayed()
        play(next)
    }

    fun play(next: Int) {
        if (next > index) markPlayed()
        index = next
        secondsLeft = length(clip)
        isPlaying = true
    }

    /** Waits for the clip to end, then plays the next one. */
    suspend fun count() {
        while (secondsLeft > 0) {
            delay(1.seconds)
            secondsLeft -= 1
        }
        finish()
    }

    fun finish() = if (hasNext && !isPaused) playNext() else markPlayed()

    private fun markPlayed() {
        val item = entries[index].queueItem ?: return
        entries = entries.mapIndexed { place, entry -> if (place == index) entry.copy(queueItem = null) else entry }
        // A clip that stays in the queue is harmless.
        session.send {
            session.api.markPlayed(item)
            session.changed(LibraryPart.Queue)
        }
    }

    private companion object {
        fun length(clip: Clip) = ceil(clip.length ?: 30.0).toInt() + 3
    }
}

@Composable
private fun Player(title: String, model: PlaybackModel, nav: Navigator) {
    val clip = model.clip
    val place = model.index
    val session = LocalSession.current
    LaunchedEffect(place, model.isCounting) { if (model.isCounting) model.count() }
    LaunchedEffect(clip.id) {
        // Lists leave out the person's own vote.
        try {
            val found = nav.api.clip(clip.id)
            session.read(found)
            model.update(place) { found }
        } catch (_: ApiError) {
        }
    }
    // Twitch stops the clip in the background. The screen's own lifecycle also ends when another screen covers it.
    LifecycleEventEffect(Lifecycle.Event.ON_STOP, LocalActivity.current as LifecycleOwner) { model.isPaused = true }
    DisposableEffect(model) { onDispose { model.changePlaying(false) } }

    StageScreen(title, hidesBar = true, nav::back) { isLandscape ->
        ClipStage(
            clip, isLandscape, model.isPlaying, model::changePlaying, nav::back,
            onPlayerChange = { model.showsPlayer = it },
            onEnd = model::finish,
            rail = {
                if (model.entries.size > 1) Controls(model)
                if (model.isCounting && model.hasNext) {
                    Text("${model.secondsLeft} s", Modifier.clearAndSetSemantics {}, Theme.textSecondary, style = Theme.data)
                }
            },
        ) { Details(model, clip, place, nav) }
    }
}

@Composable
private fun Controls(model: PlaybackModel) {
    ActionButton("Previous clip", R.drawable.ic_previous, enabled = model.index > 0) { model.play(model.index - 1) }
    ActionButton("Next clip", R.drawable.ic_next, enabled = model.hasNext) { model.playNext() }
    ActionButton(
        if (model.isPaused) "Turn on autoplay" else "Turn off autoplay",
        if (model.isPaused) R.drawable.ic_play else R.drawable.ic_pause, enabled = model.hasNext,
    ) { model.isPaused = !model.isPaused }
    ActionButton(
        if (model.isShuffled) "Turn off shuffle" else "Turn on shuffle", R.drawable.ic_shuffle, Modifier.ringed(model.isShuffled),
    ) { model.isShuffled = !model.isShuffled }
    ActionButton(if (model.loops) "Turn off loop" else "Turn on loop", R.drawable.ic_loop, Modifier.ringed(model.loops)) {
        model.loops = !model.loops
    }
}

/** Marks a button for something that is on. */
private fun Modifier.ringed(isOn: Boolean) = if (isOn) border(1.dp, Theme.link, CircleShape) else this

@Composable
private fun Details(model: PlaybackModel, clip: Clip, place: Int, nav: Navigator) = LazyColumn(Modifier.fillMaxSize()) {
    item {
        Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
            Text(clip.title, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
            Text(
                "${place + 1} of ${model.entries.size} · ${clip.byline}", color = Theme.textTertiary, style = Theme.data,
            )
            if (model.entries.size > 1) {
                Row(Modifier.intoMargins()) { Controls(model) }
                val status = when {
                    !model.hasNext -> "Last clip"
                    model.isPaused -> "Autoplay is off"
                    model.isCounting -> "Next clip in ${model.secondsLeft} s"
                    else -> "Autoplay is on"
                }
                Text(status, color = Theme.textSecondary, style = Theme.body)
            }
            ClipActions(clip) { model.update(place, it) }
            val comments = clip.commentCount?.takeIf { it > 0 }?.let { "Comments ($it)" } ?: "Comments"
            SecondaryButton(comments) { nav.open(CommentsRoute(clip.id)) }
            SecondaryButton("Open clip page") { nav.openClip(clip) }
        }
    }
    items(model.entries.size - place - 1) { offset ->
        val next = place + 1 + offset
        val upcoming = model.entries[next].clip
        HorizontalDivider(color = Theme.border)
        LinkRow(upcoming.title, upcoming.byline, image = upcoming.picture) { model.play(next) }
    }
}
