package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Whether clpr's countdowns use this person's clips. */
@Serializable
data class CountdownControls(
    val excluded: Boolean,
    /** "admin" when clpr left the clips out on request. */
    val exclusionSource: String? = null,
    val featured: Boolean,
) {
    val isExcludedByStaff get() = excluded && exclusionSource == "admin"
}

/** A place that one of this person's clips took in a countdown. */
@Serializable
data class Placement(
    val editionDate: String,
    val seriesSlug: String,
    val seriesName: String,
    val position: Int,
    val clipId: String,
    val title: String,
    val thumbnailUrl: String? = null,
    val countdown: Video? = null,
    val short: Video? = null,
) {
    @Serializable
    data class Video(val youtubeVideoId: String, val viewCount: Int? = null) {
        val viewsText get() = viewCount?.let { count(it, "view") } ?: "views pending"
    }
}

data class CountdownStatus(val controls: CountdownControls, val placements: List<Placement>)

suspend fun ApiClient.countdownStatus(): CountdownStatus = coroutineScope {
    val controls = async { get<Envelope<CountdownControls>>("users/me/countdowns").data }
    val placements = async { get<ListEnvelope<Placement>>("users/me/countdowns/placements").data.orEmpty() }
    CountdownStatus(controls.await(), placements.await())
}

suspend fun ApiClient.leaveOutOfCountdowns(excluded: Boolean): CountdownControls =
    send<Envelope<CountdownControls>>(
        Method.PUT, "users/me/countdowns/exclusion", buildJsonObject { put("excluded", excluded) },
    ).data

suspend fun ApiClient.stopFeaturing(): CountdownControls =
    send<Envelope<CountdownControls>>(Method.DELETE, "users/me/countdowns/feature").data

private enum class CountdownQuestion { LeaveOut, StopFeaturing }

@Composable
fun MyCountdowns(nav: Navigator) {
    val session = LocalSession.current
    val api = nav.api
    val model = viewModel(key = "countdowns") { LoadedModel { api.countdownStatus() } }
    var question by remember { mutableStateOf<CountdownQuestion?>(null) }

    /** Shows [expected] at once, and goes back if [request] fails. */
    fun change(expected: CountdownControls, request: suspend () -> CountdownControls) {
        val before = model.value ?: return
        model.value = before.copy(controls = expected)
        session.send {
            try {
                model.value = before.copy(controls = request())
            } catch (error: ApiError) {
                model.value = before
                session.show(error, "Couldn't save the change.")
            }
        }
    }

    fun leaveOut(excluded: Boolean) {
        val controls = model.value?.controls ?: return
        change(controls.copy(excluded = excluded)) { api.leaveOutOfCountdowns(excluded) }
    }

    Loaded(model, "countdown settings") { status ->
        LazyColumn {
            item {
                Settings(
                    status.controls,
                    onLeaveOut = { if (it) question = CountdownQuestion.LeaveOut else leaveOut(false) },
                    onStopFeaturing = { question = CountdownQuestion.StopFeaturing },
                )
            }
            item { FormHeading("Your clips in countdowns", Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
            if (status.placements.isEmpty()) {
                item { Note("None of your clips has placed in a countdown yet.", Modifier.padding(16.dp)) }
            }
            items(status.placements) { PlacementRows(it, nav) }
            if (status.placements.isNotEmpty()) {
                item {
                    Note(
                        "View counts come from YouTube and update every few hours. Videos appear here once they are public.",
                        Modifier.padding(16.dp),
                    )
                }
            }
        }
    }

    when (question) {
        CountdownQuestion.LeaveOut -> ConfirmDialog(
            "Leave your clips out?",
            "Clips already in YouTube videos are removed, or the videos edited, within 7 days.",
            "Leave my clips out", { question = null },
        ) { leaveOut(true) }
        CountdownQuestion.StopFeaturing -> ConfirmDialog(
            "Stop featuring your clips?", "Clip packs made for you stop being available.", "Stop featuring",
            { question = null },
        ) {
            val controls = model.value?.controls ?: return@ConfirmDialog
            change(controls) { api.stopFeaturing() }
        }
        null -> {}
    }
}

@Composable
private fun Settings(controls: CountdownControls, onLeaveOut: (Boolean) -> Unit, onStopFeaturing: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
        Note("clpr's daily countdowns and Shorts on YouTube use public Twitch clips, each credited to its broadcaster.")
        SwitchRow(
            "Leave my clips out",
            if (controls.isExcludedByStaff) "Your clips are left out at your request. Contact us to change this."
            else "Keeps your clips out of new countdowns and off the countdown pages. Clips already in YouTube " +
                "videos are removed, or the videos edited, within 7 days.",
            controls.excluded, enabled = !controls.isExcludedByStaff, onChange = onLeaveOut,
        )
        if (controls.featured) {
            Note("Your clips are featured: clpr downloads them through Twitch's official clip download API.")
            SecondaryButton("Stop featuring my clips", onClick = onStopFeaturing)
        } else if (!controls.excluded) {
            FormHeading("Feature your clips")
            Note(
                "Connect your channel on clpr.tv and clpr downloads your clips through Twitch's official API, so " +
                    "they can rank in the daily countdowns and Shorts on YouTube. You see here where each clip " +
                    "placed and the views it got. Twitch asks you to allow “Manage clips”; you can stop at any time.",
            )
            WebButton("Connect on clpr.tv", Website.SETTINGS)
        }
    }
}

@Composable
private fun PlacementRows(placement: Placement, nav: Navigator) {
    val uriHandler = LocalUriHandler.current
    val day = countdownDay(placement.editionDate)

    @Composable
    fun video(title: String, url: String) {
        TextButton({ uriHandler.openUri(url) }, Modifier.padding(start = 4.dp)) {
            Text(title, color = Theme.link, style = Theme.body)
        }
    }

    Column(horizontalAlignment = Alignment.Start) {
        HorizontalDivider(color = Theme.border)
        LinkRow(
            placement.title, "#${placement.position} · ${placement.seriesName} · $day",
            image = RowImage(placement.thumbnailUrl),
        ) { nav.open(CountdownRoute(placement.editionDate, placement.seriesSlug, placement.seriesName)) }
        placement.countdown?.let {
            video("Countdown video · ${it.viewsText}", "https://www.youtube.com/watch?v=${it.youtubeVideoId}")
        }
        placement.short?.let { video("Short · ${it.viewsText}", "https://www.youtube.com/shorts/${it.youtubeVideoId}") }
    }
}

@Composable
fun Note(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier, Theme.textSecondary, style = Theme.body)
