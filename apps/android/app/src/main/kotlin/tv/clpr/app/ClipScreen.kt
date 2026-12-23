package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch

/** Shows [initial] at once if there is one, then checks that it is still available. */
class ClipModel(private val id: String, initial: Clip?, private val api: ApiClient) : ViewModel() {
    var clip by mutableStateOf(initial)
        private set
    var topics by mutableStateOf<List<ClipTopic>>(emptyList())
        private set
    /** Why there is no clip, or why the one shown couldn't be checked. */
    var error by mutableStateOf<ApiError?>(null)
        private set

    /** The screen calls this each time it appears, so the comment count is current. */
    fun load() {
        error = null
        viewModelScope.launch {
            try {
                clip = api.clip(id)
            } catch (failure: ApiError) {
                error = failure
                if (failure.isMissing) clip = null
                if (clip == null) return@launch
            }
            // Topics are extra; the clip is complete without them.
            try {
                topics = api.topicsOfClip(id)
            } catch (_: ApiError) {
            }
        }
    }
}

@Composable
fun ClipScreen(
    model: ClipModel, onBack: () -> Unit, onOpen: (ClipCollection) -> Unit, onComments: () -> Unit,
) = BoxWithConstraints {
    LaunchedEffect(model) { model.load() }
    val clip = model.clip
    val error = model.error
    // On its side a phone is too short for both the bar and Twitch's minimum
    // height, so a back button beside the player replaces the bar. Measured here
    // because the window's own size can lag a frame behind, which restarts the player.
    val isLandscape = maxWidth > maxHeight
    Scaffold(
        topBar = {
            if (clip == null || !isLandscape) {
                TitleBar(clip?.broadcasterName ?: "Clip", onBack)
            }
        },
        // Side insets from landscape last a frame too long, which would also restart the player.
        contentWindowInsets = WindowInsets.safeDrawing.let { if (isLandscape) it else it.only(WindowInsetsSides.Vertical) },
    ) { padding ->
        Box(Modifier.fillMaxSize().padding(padding)) {
            when {
                clip != null -> ClipContent(clip, model.topics, isLandscape, onBack, onOpen, onComments)
                error == null -> Loading("Loading clip", Modifier.align(Alignment.Center))
                error.isMissing -> Message("Clip unavailable", error.advice)
                else -> Message(error.title("clips"), error.advice) { RetryButton(model::load) }
            }
        }
    }
}

/** The player sits above the scrolling details, so nothing can slide over it. */
@Composable
private fun ClipContent(
    clip: Clip,
    topics: List<ClipTopic>,
    isLandscape: Boolean,
    onBack: () -> Unit,
    onOpen: (ClipCollection) -> Unit,
    onComments: () -> Unit,
) {
    var reports by rememberSaveable { mutableStateOf(false) }
    if (reports) ReportDialog(ReportTarget(ReportTarget.Kind.Clip, clip.id)) { reports = false }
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
                if (!isLandscape) ClipDetails(clip, topics, onOpen, onComments) { reports = true }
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
private fun ClipDetails(
    clip: Clip,
    topics: List<ClipTopic>,
    onOpen: (ClipCollection) -> Unit,
    onComments: () -> Unit,
    onReport: () -> Unit,
) {
    val session = LocalSession.current
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(clip.title, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
        Text("${clip.viewsText} · ${clip.ageText}", color = Theme.textTertiary, style = Theme.data)
        Text("Clipped by ${clip.creatorName}", color = Theme.textTertiary, style = Theme.data)
        SecondaryButton(clip.commentCount?.takeIf { it > 0 }?.let { "Comments ($it)" } ?: "Comments", onClick = onComments)
        WebButton("Watch on Twitch", clip.twitchClipUrl)
        Column {
            clip.broadcasterId?.let {
                CollectionLink("Creator", ClipCollection(ClipCollection.Kind.Creator, it, clip.broadcasterName), onOpen)
            }
            if (clip.gameId != null && clip.gameName != null) {
                CollectionLink("Category", ClipCollection(ClipCollection.Kind.Category, clip.gameId, clip.gameName), onOpen)
            }
            topics.forEach { CollectionLink("Topic", it.collection, onOpen) }
            Text(
                "Report this clip",
                Modifier.fillMaxWidth()
                    .clickable(role = Role.Button) {
                        session.perform("report this clip", "Couldn't open the report.") { onReport() }
                    }
                    .heightIn(min = 48.dp).wrapContentHeight(),
                Theme.link, style = Theme.body,
            )
        }
    }
}

/** The title moves below [kind] when large text leaves no room beside it. */
@Composable
private fun CollectionLink(kind: String, collection: ClipCollection, onOpen: (ClipCollection) -> Unit) {
    FlowRow(
        Modifier.fillMaxWidth().clickable(role = Role.Button) { onOpen(collection) }.heightIn(min = 48.dp)
            .wrapContentHeight().clearAndSetSemantics { contentDescription = "$kind, ${collection.title}" },
        Arrangement.spacedBy(8.dp),
    ) {
        Text(kind, Modifier.alignByBaseline(), Theme.textTertiary, style = Theme.data)
        Text(collection.title, Modifier.alignByBaseline(), Theme.link, style = Theme.body)
    }
}
