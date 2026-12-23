package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min

/**
 * A screen around a [ClipStage]. On its side a phone is too short for both the title bar and
 * Twitch's minimum height, so the stage's own back button replaces the bar if [hidesBar] allows it.
 */
@Composable
fun StageScreen(
    title: String, hidesBar: Boolean, onBack: () -> Unit, content: @Composable BoxScope.(isLandscape: Boolean) -> Unit,
) = BoxWithConstraints {
    // Measured here because the window's own size can lag a frame behind, which restarts the player.
    val isLandscape = maxWidth > maxHeight
    Scaffold(
        topBar = { if (!hidesBar || !isLandscape) TitleBar(title, onBack) },
        // Side insets from landscape last a frame too long, which would also restart the player.
        contentWindowInsets = WindowInsets.safeDrawing.let { if (isLandscape) it else it.only(WindowInsetsSides.Vertical) },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding)) { content(isLandscape) }
    }
}

/**
 * A clip's player, or its picture until it plays. The player sits above the scrolling [details], so
 * nothing can slide over it. In landscape a back button and [rail] stand beside it instead.
 * [onPlayerChange] says when the player appears and goes away, which also happens when the phone turns.
 * [onEnd] is called when an uploaded clip has played to its end; Twitch's player doesn't say.
 */
@Composable
fun ClipStage(
    clip: Clip,
    isLandscape: Boolean,
    isPlaying: Boolean,
    onPlayingChange: (Boolean) -> Unit,
    onBack: () -> Unit,
    onPlayerChange: (Boolean) -> Unit = {},
    recordsHistory: Boolean = true,
    onEnd: () -> Unit = {},
    rail: @Composable ColumnScope.() -> Unit = {},
    details: @Composable () -> Unit,
) = BoxWithConstraints {
    var playerFailed by remember(clip.id) { mutableStateOf(false) }
    val width = if (isLandscape) maxWidth - 48.dp else maxWidth
    val playerSize = when (clip.player) {
        Clip.Player.Twitch -> twitchPlayerSize(DpSize(width, maxHeight))
        Clip.Player.Video -> DpSize(width, min(maxHeight, width * 9 / 16))
        Clip.Player.None -> null
    }
    // The player keeps its place in this tree when the phone turns, so it keeps playing.
    Row {
        if (isLandscape) {
            Column(Modifier.width(48.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                BackButton(onBack)
                rail()
            }
        }
        Column {
            if (isPlaying && !playerFailed && playerSize != null) {
                key(clip.id) {
                    if (clip.player == Clip.Player.Video) {
                        UploadedPlayer(clip, { playerFailed = true }, onEnd, Modifier.size(playerSize))
                    } else {
                        TwitchPlayer(clip.twitchClipId, { playerFailed = true }, Modifier.size(playerSize))
                        val session = LocalSession.current
                        LaunchedEffect(Unit) { if (recordsHistory) session.recordWatching(clip) }
                    }
                }
                DisposableEffect(Unit) {
                    onPlayerChange(true)
                    onDispose { onPlayerChange(false) }
                }
            } else {
                // On its side the notice needs room below the poster.
                val poster = if (isLandscape) Modifier.weight(1f, fill = false) else Modifier
                if (playerSize == null) {
                    ClipThumbnail(clip, poster.clearAndSetSemantics {})
                } else {
                    Poster(clip, poster) { playerFailed = false; onPlayingChange(true) }
                }
                val player = if (clip.player == Clip.Player.Video) "This video didn't play." else "The Twitch player didn't load."
                when {
                    playerFailed -> Notice("$player Check your connection and try again.")
                    clip.player == Clip.Player.None ->
                        Notice(clip.origin?.let { "This clip only plays on $it." } ?: "This video isn't ready yet.")
                    playerSize == null -> Notice("Turn your phone sideways to play this clip here.")
                }
            }
            if (!isLandscape) details()
        }
    }
}

@Composable
private fun Poster(clip: Clip, modifier: Modifier, onPlay: () -> Unit) {
    Box(
        modifier.clickable(role = Role.Button, onClick = onPlay)
            .clearAndSetSemantics { contentDescription = "Play clip" },
        Alignment.Center,
    ) {
        ClipThumbnail(clip)
        Box(Modifier.size(64.dp).background(Theme.action), Alignment.Center) {
            Icon(painterResource(R.drawable.ic_play), contentDescription = null, tint = Theme.background)
        }
    }
}
