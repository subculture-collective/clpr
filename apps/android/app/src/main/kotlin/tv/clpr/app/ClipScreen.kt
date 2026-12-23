package tv.clpr.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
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
    var tags by mutableStateOf<List<ClipTag>>(emptyList())
        private set
    var related by mutableStateOf<List<Clip>>(emptyList())
        private set
    var placements by mutableStateOf<List<CountdownFeature>>(emptyList())
        private set
    /** Why there is no clip, or why the one shown couldn't be checked. */
    var error by mutableStateOf<ApiError?>(null)
        private set

    /** The screen calls this each time it appears, so the comment count is current. */
    fun load(session: Session) {
        error = null
        viewModelScope.launch {
            try {
                clip = api.clip(id)
                clip?.let(session::read)
            } catch (failure: ApiError) {
                error = failure
                if (failure.isMissing) clip = null
                if (clip == null) return@launch
            }
            topics = extra { api.topicsOfClip(id) }
            tags = extra { api.tagsOfClip(id) }
            related = extra { api.relatedClips(id) }
            placements = extra { api.countdownFeatures("clip_id" to id) }
        }
    }

    /** Shows what the person did to the clip. */
    fun update(change: (Clip) -> Clip) {
        clip = clip?.let(change)
    }

    /** Topics, tags and related clips are extra; the clip is complete without them. */
    private suspend fun <T> extra(fetch: suspend () -> List<T>) = try {
        fetch()
    } catch (_: ApiError) {
        emptyList()
    }
}

@Composable
fun ClipScreen(model: ClipModel, nav: Navigator) {
    val session = LocalSession.current
    LaunchedEffect(model) { model.load(session) }
    val clip = model.clip
    val error = model.error
    var isPlaying by remember { mutableStateOf(false) }
    StageScreen(clip?.broadcasterName ?: "Clip", hidesBar = clip != null, nav::back) { isLandscape ->
        when {
            clip != null -> ClipStage(clip, isLandscape, isPlaying, { isPlaying = it }, nav::back) {
                ClipDetails(clip, model, nav)
            }
            error == null -> Loading("Loading clip", Modifier.align(Alignment.Center))
            error.isMissing -> Message("Clip unavailable", error.advice)
            else -> Message(error.title("clips"), error.advice) { RetryButton { model.load(session) } }
        }
    }
}

@Composable
private fun ClipDetails(clip: Clip, model: ClipModel, nav: Navigator) {
    val session = LocalSession.current
    var reports by rememberSaveable { mutableStateOf(false) }
    if (reports) ReportDialog(ReportTarget(ReportTarget.Kind.Clip, clip.id)) { reports = false }
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(clip.title, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
        Text(clip.statsText, color = Theme.textTertiary, style = Theme.data)
        ClippedBy(clip, nav::open)
        clip.submittedBy?.let {
            Text(
                "Submitted by ${it.displayName}",
                Modifier.fillMaxWidth().clickable(role = Role.Button) { nav.open(UserRoute(it.username)) }
                    .heightIn(min = 48.dp).wrapContentHeight(),
                Theme.link, style = Theme.body,
            )
        }
        ClipActions(clip, update = model::update)
        SecondaryButton(clip.commentCount?.takeIf { it > 0 }?.let { "Comments ($it)" } ?: "Comments") {
            nav.open(CommentsRoute(clip.id))
        }
        clip.origin?.let { WebButton("Watch on $it", clip.twitchClipUrl) }
        CountdownFeatures(model.placements, nav::open)
        clip.archiveSource?.let { ArchiveSourceLink(it) }
        Column {
            clip.broadcasterId?.let {
                CollectionLink("Creator", ClipCollection(ClipCollection.Kind.Creator, it, clip.broadcasterName), nav::open)
            }
            if (clip.gameId != null && clip.gameName != null) {
                CollectionLink("Category", ClipCollection(ClipCollection.Kind.Category, clip.gameId, clip.gameName), nav::open)
            }
            model.topics.forEach { CollectionLink("Topic", it.collection, nav::open) }
            ClipExtras(model.tags, model.related, { nav.open(TagRoute(it.slug, it.label)) }, nav::openClip)
            Text(
                "Report this clip",
                Modifier.fillMaxWidth()
                    .clickable(role = Role.Button) {
                        session.perform("report this clip", "Couldn't open the report.") { reports = true }
                    }
                    .heightIn(min = 48.dp).wrapContentHeight(),
                Theme.link, style = Theme.body,
            )
        }
    }
}

/** Leads to the other clips they made, when Twitch said who they are. */
@Composable
private fun ClippedBy(clip: Clip, onOpen: (ClipCollection) -> Unit) {
    val text = "Clipped by ${clip.creatorName}"
    val id = clip.creatorId
    if (id.isNullOrEmpty() || clip.creatorName.isEmpty()) {
        Text(text, color = Theme.textTertiary, style = Theme.data)
    } else {
        Text(
            text,
            Modifier.fillMaxWidth()
                .clickable(role = Role.Button) { onOpen(ClipCollection(ClipCollection.Kind.ClippedBy, id, clip.creatorName)) }
                .heightIn(min = 48.dp).wrapContentHeight(),
            Theme.link, style = Theme.body,
        )
    }
}

@Composable
private fun ArchiveSourceLink(source: ArchiveSource) {
    val uriHandler = LocalUriHandler.current
    Column {
        // The address is the submitter's, so only a secure one is opened.
        val opens = if (source.url.startsWith("https://")) {
            Modifier.clickable(role = Role.Button) { uriHandler.openUri(source.url) }
        } else {
            Modifier
        }
        Text(
            "Source: ${source.title}", Modifier.fillMaxWidth().then(opens).heightIn(min = 48.dp).wrapContentHeight(),
            if (source.url.startsWith("https://")) Theme.link else Theme.textSecondary, style = Theme.body,
        )
        Text("Provenance declared by the archive, not verified by clpr.", color = Theme.textTertiary, style = Theme.data)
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
