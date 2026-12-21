package tv.clpr.app

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch

/** Shows [initial] at once if there is one, then checks that it is still available. */
class ClipModel(private val id: String, initial: Clip?, private val api: ApiClient) : ViewModel() {
    var clip by mutableStateOf(initial)
        private set
    /** Why there is no clip, or why the one shown couldn't be checked. */
    var error by mutableStateOf<ApiError?>(null)
        private set

    init {
        load()
    }

    fun load() {
        error = null
        viewModelScope.launch {
            try {
                clip = api.clip(id)
            } catch (failure: ApiError) {
                error = failure
                if (failure.isMissing) clip = null
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ClipScreen(model: ClipModel, onBack: () -> Unit) = BoxWithConstraints {
    val clip = model.clip
    val error = model.error
    // On its side a phone is too short for both the bar and Twitch's minimum
    // height, so a back button beside the player replaces the bar. Measured here
    // because the window's own size can lag a frame behind, which restarts the player.
    val isLandscape = maxWidth > maxHeight
    Scaffold(
        topBar = {
            if (clip == null || !isLandscape) {
                TopAppBar(
                    title = {
                        Text(
                            clip?.broadcasterName ?: "Clip", Modifier.semantics { heading() },
                            maxLines = 1, overflow = TextOverflow.Ellipsis, style = Theme.title,
                        )
                    },
                    navigationIcon = { BackButton(onBack) },
                )
            }
        },
        // Side insets from landscape last a frame too long, which would also restart the player.
        contentWindowInsets = WindowInsets.safeDrawing.let { if (isLandscape) it else it.only(WindowInsetsSides.Vertical) },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            when {
                clip != null -> ClipContent(clip, isLandscape, onBack)
                error == null -> Loading("Loading clip", Modifier.align(Alignment.Center))
                error.isMissing -> Message("Clip unavailable", error.advice)
                else -> Message(error.title("clips"), error.advice) { RetryButton(model::load) }
            }
        }
    }
}

/** The player sits above the scrolling details, so nothing can slide over it. */
@Composable
private fun ClipContent(clip: Clip, isLandscape: Boolean, onBack: () -> Unit) {
    var isPlaying by remember { mutableStateOf(false) }
    var playerFailed by remember { mutableStateOf(false) }
    BoxWithConstraints {
        val playerSize = twitchPlayerSize(DpSize(if (isLandscape) maxWidth - 48.dp else maxWidth, maxHeight))
        // The player keeps its place in this tree when the phone turns, so it keeps playing.
        Row {
            if (isLandscape) BackButton(onBack)
            Column {
                if (isPlaying && playerSize != null) {
                    TwitchPlayer(
                        clip.twitchClipId,
                        onFailure = { isPlaying = false; playerFailed = true },
                        Modifier.size(playerSize),
                    )
                } else {
                    // On its side the notice needs room below the poster.
                    val poster = if (isLandscape) Modifier.weight(1f, fill = false) else Modifier
                    if (playerSize == null) {
                        ClipThumbnail(clip, poster.clearAndSetSemantics {})
                    } else {
                        Poster(clip, poster) { isPlaying = true; playerFailed = false }
                    }
                    if (playerFailed) {
                        Notice("The Twitch player didn't load. Check your connection and try again.")
                    } else if (playerSize == null) {
                        Notice("Turn your phone sideways to play this clip here.")
                    }
                }
                if (!isLandscape) ClipDetails(clip)
            }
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

@Composable
private fun ClipDetails(clip: Clip) {
    val uriHandler = LocalUriHandler.current
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(clip.title, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
        Text("${clip.viewsText} · ${clip.ageText}", color = Theme.textTertiary, style = Theme.data)
        Text("Clipped by ${clip.creatorName}", color = Theme.textTertiary, style = Theme.data)
        OutlinedButton(
            { uriHandler.openUri(clip.twitchClipUrl) },
            Modifier.fillMaxWidth().heightIn(min = 48.dp),
            shape = RectangleShape,
            border = BorderStroke(1.dp, Theme.link),
        ) { Text("Watch on Twitch", color = Theme.link, style = Theme.title) }
    }
}

@Composable
private fun BackButton(onClick: () -> Unit) {
    IconButton(onClick) { Icon(painterResource(R.drawable.ic_back), "Back", tint = Theme.textPrimary) }
}
