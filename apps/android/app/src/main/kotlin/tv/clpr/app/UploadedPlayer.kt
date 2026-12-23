package tv.clpr.app

import android.view.View
import androidx.annotation.OptIn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.net.toUri
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import androidx.media3.ui.R.id as PlayerIds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.delay
import kotlinx.serialization.Serializable

/**
 * Plays a clip that was uploaded to clpr. Unlike Twitch's player it has no smallest size,
 * goes on where the person stopped, and shows the clip's captions.
 */
@OptIn(UnstableApi::class) // For the choice of buttons.
@Composable
fun UploadedPlayer(clip: Clip, onFailure: () -> Unit, onEnd: () -> Unit, modifier: Modifier = Modifier) {
    val session = LocalSession.current
    val context = LocalContext.current
    val currentOnFailure by rememberUpdatedState(onFailure)
    val currentOnEnd by rememberUpdatedState(onEnd)
    val player = remember {
        // It pauses other sound, and stops for a call or unplugged headphones.
        val sound = AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build()
        ExoPlayer.Builder(context).setAudioAttributes(sound, true).setHandleAudioBecomingNoisy(true).build()
    }
    DisposableEffect(player) {
        player.addListener(object : Player.Listener {
            private var isStream = false

            // The address doesn't say what it leads to: what isn't a file may still be a stream.
            override fun onPlayerError(error: PlaybackException) {
                if (isStream || error.errorCode != PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED) return currentOnFailure()
                isStream = true
                val item = player.currentMediaItem?.buildUpon()?.setMimeType(MimeTypes.APPLICATION_M3U8)?.build() ?: return currentOnFailure()
                player.setMediaItem(item, player.currentPosition)
                player.prepare()
            }

            override fun onPlaybackStateChanged(state: Int) {
                if (state == Player.STATE_ENDED) currentOnEnd()
            }
        })
        onDispose {
            session.recordPlace(clip, player)
            player.release()
        }
    }
    LaunchedEffect(player) {
        val start = session.placeToResume(clip)
        player.setMediaItem(session.api.mediaItem(clip), start * 1000L)
        player.prepare()
        player.play()
        while (true) {
            delay(30.seconds)
            if (player.isPlaying) session.recordPlace(clip, player)
        }
    }
    LifecycleResumeEffect(player) { onPauseOrDispose { player.pause() } }
    AndroidView(
        {
            PlayerView(it).apply {
                this.player = player
                setShowSubtitleButton(true)
                setShowPreviousButton(false)
                setShowNextButton(false)
                setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
                // The player gives these two a name only once the video has loaded.
                findViewById<View>(PlayerIds.exo_rew_with_amount)?.contentDescription = "Go back"
                findViewById<View>(PlayerIds.exo_ffwd_with_amount)?.contentDescription = "Go forward"
            }
        },
        modifier, onRelease = { it.player = null },
    )
}

private fun ApiClient.mediaItem(clip: Clip): MediaItem {
    val captions = MediaItem.SubtitleConfiguration.Builder("${baseUrl}/clips/${clip.id}/captions".toUri())
        .setMimeType(MimeTypes.TEXT_VTT).setLanguage("en").setSelectionFlags(C.SELECTION_FLAG_DEFAULT).build()
    return MediaItem.Builder().setUri(baseUrl.resolve(clip.videoUrl.orEmpty()).toString())
        .setSubtitleConfigurations(listOf(captions)).build()
}

@Serializable
class PlaceInClip(val progressSeconds: Int, val completed: Boolean)

/** The second to start an uploaded clip at. A clip that was nearly over starts again. */
private suspend fun Session.placeToResume(clip: Clip): Int {
    if (!isSignedIn) return 0
    val place = try {
        api.get<PlaceInClip>("clips/${clip.id}/progress")
    } catch (_: ApiError) {
        return 0
    }
    val isNearAnEnd = place.progressSeconds < 5 || place.progressSeconds > (clip.length ?: Double.MAX_VALUE) - 5
    return if (place.completed || isNearAnEnd) 0 else place.progressSeconds
}

private fun Session.recordPlace(clip: Clip, player: Player) {
    val seconds = (player.currentPosition / 1000).toInt()
    val length = player.duration.takeIf { it != C.TIME_UNSET }?.div(1000)?.toInt() ?: return
    if (!isSignedIn || seconds < 1 || length < 1) return
    // The history is a convenience; nobody needs to hear that it missed a clip.
    send {
        api.recordWatching(clip.id, seconds.coerceAtMost(length), length)
        changed(LibraryPart.History)
    }
}
