package tv.clpr.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

private enum class DashboardPart(val title: String) { Clips("Clips"), Countdowns("Countdowns"), Packs("Clip packs") }

/** A creator's clips, for the creator and for moderators. Creators also see their countdowns and clip packs. */
@Composable
fun DashboardScreen(creatorId: String, nav: Navigator) {
    val account = LocalSession.current.account
    if (account?.manages(creatorId) != true) {
        Screen("Creator dashboard", nav::back) { modifier ->
            Column(modifier) { Message("Not your dashboard", "Only the creator and moderators can manage these clips.") }
        }
        return
    }
    val model = viewModel { PagedListModel(Clip::id) { page: Int? -> nav.api.creatorClips(creatorId, page ?: 1) } }
    var part by rememberSaveable { mutableStateOf(DashboardPart.Clips) }

    Screen("Creator dashboard", nav::back, actions = {
        // Analytics are found by the name stored on the clips.
        val name = model.items?.firstOrNull()?.creatorName
        if (name != null && part == DashboardPart.Clips) {
            TextButton({ nav.open(AnalyticsRoute(name)) }) { Text("Analytics", color = Theme.link, style = Theme.title) }
        }
    }) { modifier ->
        Column(modifier) {
            // Countdowns and clip packs belong to the person who is signed in.
            if (account.creatorId == creatorId) {
                SegmentPicker(DashboardPart.entries, part, DashboardPart::title) { part = it }
            }
            when (part) {
                DashboardPart.Clips -> CreatorClips(model, nav)
                DashboardPart.Countdowns -> MyCountdowns(nav)
                DashboardPart.Packs -> ClipPacks(nav.api)
            }
        }
    }
}

@Composable
private fun CreatorClips(model: PagedListModel<Clip, Int>, nav: Navigator) {
    val session = LocalSession.current
    var renaming by remember { mutableStateOf<Clip?>(null) }

    fun change(id: String, change: (Clip) -> Clip) =
        model.update { clips -> clips.map { if (it.id == id) change(it) else it } }

    fun setHidden(clip: Clip, hidden: Boolean) {
        change(clip.id) { it.copy(isHidden = hidden) }
        session.send {
            try {
                nav.api.setHidden(clip.id, hidden)
                session.show(if (hidden) "Clip hidden." else "Clip is public again.")
            } catch (error: ApiError) {
                change(clip.id) { it.copy(isHidden = !hidden) }
                session.show(
                    error.clipChangeRefusal(isShowing = !hidden) ?: "Couldn't update the clip. ${error.advice}",
                    isProblem = true,
                )
            }
        }
    }

    PagedList(model, ListCopy("clips", "No clips yet", "Clips made with this Twitch account show up here.")) { _, clip ->
        Row {
            Box(Modifier.weight(1f)) {
                val detail = listOfNotNull("Hidden".takeIf { clip.isHidden == true }, clip.statsText).joinToString(" · ")
                LinkRow(clip.title, detail, image = clip.picture) { nav.openClip(clip) }
            }
            Box(Modifier.padding(top = 8.dp, end = 4.dp)) {
                OverflowMenu("More for ${clip.title}", Theme.link) { close ->
                    MenuItem("Rename") { close(); renaming = clip }
                    val isHidden = clip.isHidden == true
                    MenuItem(if (isHidden) "Show clip" else "Hide clip") { close(); setHidden(clip, !isHidden) }
                }
            }
        }
    }

    renaming?.let { clip ->
        var title by rememberSaveable(clip.id) { mutableStateOf(clip.title) }
        FormDialog(
            "Rename clip", "Save", "Couldn't save the title.", title.isNotBlank(), { renaming = null },
            onSave = {
                nav.api.rename(clip.id, title.trim())
                change(clip.id) { it.copy(title = title.trim()) }
                session.show("Title saved.")
            },
            explain = { it.clipChangeRefusal() },
        ) { FormField("Title", title, { title = it }, limit = 255, isLong = true) }
    }
}

/** Why the API won't let a creator change a clip, when it is something to say. */
fun ApiError.clipChangeRefusal(isShowing: Boolean = false): String? = when {
    this is ApiError.RateLimited -> "You're making changes too quickly. Wait a minute and try again."
    this !is ApiError.Server -> null
    isShowing && (status == 403 || status == 409) -> message ?: "This clip can't be shown again."
    status == 403 -> "You don't have permission to change this clip."
    status == 409 -> message ?: "This clip can't be changed right now."
    else -> null
}

suspend fun ApiClient.creatorClips(creatorId: String, page: Int): Page<Clip, Int> =
    get<ListEnvelope<Clip>>("creators/$creatorId/clips", "page" to "$page", "limit" to "25").page(page)

suspend fun ApiClient.rename(clip: String, title: String) {
    send<JsonObject>(Method.PUT, "clips/$clip/metadata", buildJsonObject { put("title", title) })
}

suspend fun ApiClient.setHidden(clip: String, hidden: Boolean) {
    send<JsonObject>(Method.PUT, "clips/$clip/visibility", buildJsonObject { put("is_hidden", hidden) })
}
