package tv.clpr.app

import androidx.annotation.Keep
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.time.Instant
import kotlin.time.toJavaInstant
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject

@Serializable
data class SmartPlaylistRoute(val id: String)

/** Rules that make a new playlist whenever they run. */
@Serializable
data class SmartPlaylist(
    val id: String,
    val name: String,
    val description: String?,
    val sort: Sort,
    val timeframe: Timeframe?,
    val clipLimit: Int,
    val visibility: PlaylistVisibility,
    val isActive: Boolean,
    val schedule: Schedule,
    val retentionDays: Int,
    val titleTemplate: String?,
    val lastRunAt: Instant?,
    val lastGeneratedPlaylistId: String?,
    // Only admins' scripts use the ones below.
    val strategy: String? = null,
    val gameId: String? = null,
    val gameIds: List<String>? = null,
    val broadcasterId: String? = null,
    val tag: String? = null,
    val excludeTags: List<String>? = null,
    val language: String? = null,
    val minVoteScore: Int? = null,
    val minViewCount: Int? = null,
    val excludeNsfw: Boolean? = null,
    @SerialName("top_10k_streamers") val top10KStreamers: Boolean? = null,
    val seedClipId: String? = null,
) {
    val filters get() = ScriptFilters(
        strategy ?: "standard", gameId.orEmpty(), gameIds.orEmpty(), broadcasterId.orEmpty(), tag.orEmpty(),
        excludeTags.orEmpty(), language.orEmpty(), minVoteScore, minViewCount, excludeNsfw ?: true,
        top10KStreamers ?: false, seedClipId,
    )

    @Keep
    @Serializable
    enum class Sort(val title: String) {
        @SerialName("top") Top("Top"),
        @SerialName("trending") Trending("Trending"),
        @SerialName("hot") Hot("Hot"),
        @SerialName("popular") Popular("Popular"),
        @SerialName("new") New("New"),
        @SerialName("rising") Rising("Rising"),
        @SerialName("discussed") Discussed("Most discussed"),
    }

    @Keep
    @Serializable
    enum class Timeframe(val title: String) {
        @SerialName("hour") Hour("The last hour"),
        @SerialName("day") Day("The last day"),
        @SerialName("week") Week("The last week"),
        @SerialName("month") Month("The last month"),
        @SerialName("year") Year("The last year"),
    }

    @Keep
    @Serializable
    enum class Schedule(val title: String) {
        @SerialName("manual") Manual("Only when you ask"),
        @SerialName("hourly") Hourly("Every hour"),
        @SerialName("daily") Daily("Every day"),
        @SerialName("weekly") Weekly("Every week"),
        @SerialName("monthly") Monthly("Every month");

        companion object {
            /** The API refuses the others from most people. */
            val offered = listOf(Manual, Daily, Weekly)
        }
    }

    val rules get() = SmartPlaylistRules(
        name, description.orEmpty(), sort, timeframe ?: Timeframe.Week, clipLimit, visibility, isActive, schedule,
        retentionDays, titleTemplate.orEmpty(),
    )

    /** "Top · the last week · 10 clips" */
    val summary get() = listOfNotNull(
        sort.title, timeframe?.title?.replaceFirstChar(Char::lowercase), count(clipLimit, "clip"),
    ).joinToString(" · ")

    val timing get() = if (isActive) schedule.title else "Paused"
}

/** What someone fills in. It is sent as it is, and defaults would be left out. */
@Serializable
data class SmartPlaylistRules(
    val name: String,
    val description: String,
    val sort: SmartPlaylist.Sort,
    val timeframe: SmartPlaylist.Timeframe,
    val clipLimit: Int,
    val visibility: PlaylistVisibility,
    val isActive: Boolean,
    val schedule: SmartPlaylist.Schedule,
    val retentionDays: Int,
    val titleTemplate: String,
) {
    companion object {
        val New = SmartPlaylistRules(
            "", "", SmartPlaylist.Sort.Top, SmartPlaylist.Timeframe.Week, 20, PlaylistVisibility.Private, true,
            SmartPlaylist.Schedule.Weekly, 30, "",
        )
    }
}

@Composable
fun SmartPlaylistsScreen(nav: Navigator, owner: ScriptOwner = ScriptOwner.Member) {
    val session = LocalSession.current
    val isPlatform = owner == ScriptOwner.Platform
    val model = viewModel { PagedListModel(SmartPlaylist::id) { _: Int? -> Page(nav.api.smartPlaylists(owner), null) } }
    fun open(id: String) = nav.open(if (isPlatform) ScriptRoute(id) else SmartPlaylistRoute(id))
    var isCreating by rememberSaveable { mutableStateOf(false) }
    ReloadAfterChanges(LibraryPart.SmartPlaylists, model::reload)
    Screen(owner.title, nav::back, actions = {
        ActionButton("New ${owner.noun}", R.drawable.ic_add) { isCreating = true }
    }) { modifier ->
        PagedList(
            model,
            ListCopy(
                "${owner.noun}s", "No ${owner.noun}s yet",
                "Tap the plus button and choose what goes in. clpr then makes a new playlist every day or week.",
            ),
            modifier,
        ) { _, found ->
            // Admins' scripts say which strategy they follow.
            val strategy = found.filters.strategy
            val what = if (isPlatform && strategy != "standard") {
                "${ScriptStrategy.titleOf(strategy)} · ${count(found.clipLimit, "clip")}"
            } else {
                found.summary
            }
            LinkRow(found.name, "$what · ${found.timing}") { open(found.id) }
        }
    }
    if (isCreating) {
        SmartPlaylistForm(
            owner, isNew = true, SmartPlaylistRules.New, ScriptFilters().takeIf { isPlatform }, { isCreating = false },
        ) { rules, filters ->
            val made = nav.api.createSmartPlaylist(rules, owner, filters)
            session.changed(LibraryPart.SmartPlaylists)
            open(made.id)
        }
    }
}

@Composable
fun SmartPlaylistScreen(id: String, nav: Navigator, owner: ScriptOwner = ScriptOwner.Member) {
    val session = LocalSession.current
    val api = nav.api
    val model = viewModel { LoadedModel { api.smartPlaylist(id, owner) } }
    ReloadAfterChanges(LibraryPart.SmartPlaylists) { model.reload(isQuiet = true) }
    var isEditing by rememberSaveable { mutableStateOf(false) }
    var asksToDelete by rememberSaveable { mutableStateOf(false) }
    val found = model.value
    Screen(found?.name ?: owner.noun.replaceFirstChar(Char::uppercase), nav::back, actions = {
        if (found != null) OverflowMenu("More") { close ->
            MenuItem("Edit") { close(); isEditing = true }
            MenuItem("Delete ${owner.noun}") { close(); asksToDelete = true }
        }
    }) { modifier ->
        Loaded(model, "${owner.noun}s", modifier) { SmartPlaylistDetails(it, nav, owner) }
    }
    if (found == null) return
    if (isEditing) {
        SmartPlaylistForm(
            owner, isNew = false, found.rules, found.filters.takeIf { owner == ScriptOwner.Platform },
            { isEditing = false },
        ) { rules, filters ->
            api.updateSmartPlaylist(id, rules, owner, filters)
            session.changed(LibraryPart.SmartPlaylists)
        }
    }
    if (asksToDelete) {
        ConfirmDialog(
            "Delete ${found.name}?", "The playlists it made stay until their time is up.", "Delete ${owner.noun}",
            { asksToDelete = false },
        ) {
            val leave = nav.closer()
            session.perform("delete ${owner.noun}s", "Couldn't delete the ${owner.noun}.") {
                api.text(Method.DELETE, "${owner.path}/$id")
                leave()
                session.changed(LibraryPart.SmartPlaylists)
                session.show("${owner.noun.replaceFirstChar(Char::uppercase)} deleted.")
            }
        }
    }
}

@Composable
private fun SmartPlaylistDetails(found: SmartPlaylist, nav: Navigator, owner: ScriptOwner) {
    val session = LocalSession.current
    val isPlatform = owner == ScriptOwner.Platform
    var isWorking by remember { mutableStateOf(false) }
    var asksToRun by rememberSaveable { mutableStateOf(false) }

    fun run() {
        isWorking = true
        session.perform("make playlists", "") {
            try {
                val playlist = nav.api.runSmartPlaylist(found.id, owner)
                session.changed(LibraryPart.SmartPlaylists)
                session.changed(LibraryPart.Playlists)
                nav.open(PlaylistRoute(playlist.id, playlist.title))
            } catch (error: ApiError) {
                val nothing = error is ApiError.Server && error.status == 409
                session.show(
                    if (nothing) "No clips fit these rules right now." else "Couldn't make a playlist. ${error.advice}",
                    isProblem = true,
                )
            } finally {
                isWorking = false
            }
        }
    }

    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(12.dp)) {
        found.description?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Theme.textPrimary, style = Theme.body) }
        val strategy = found.filters.strategy
        for ((name, value) in listOfNotNull(
            ("Strategy" to ScriptStrategy.titleOf(strategy)).takeIf { isPlatform },
            "Which clips" to if (!isPlatform || strategy == "standard") found.summary else count(found.clipLimit, "clip"),
            "New playlist" to found.timing,
            "Who can see it" to found.visibility.title,
            "Kept for" to count(found.retentionDays, "day"),
            "Last made" to (found.lastRunAt?.let(::dayText) ?: "Not yet"),
        )) {
            Column {
                Text(name, color = Theme.textTertiary, style = Theme.data)
                Text(value, color = Theme.textSecondary, style = Theme.body)
            }
        }
        found.lastGeneratedPlaylistId?.let {
            PrimaryButton("Open the latest playlist") { nav.open(PlaylistRoute(it, found.name)) }
        }
        if (found.isActive) {
            SecondaryButton("Make a playlist now", enabled = !isWorking) { asksToRun = true }
        } else {
            Text("Edit it and turn it on to make playlists again.", color = Theme.textSecondary, style = Theme.body)
        }
    }
    if (asksToRun) {
        ConfirmDialog(
            "Make a playlist now?", "This makes a new playlist from ${found.name} right now.", "Make playlist",
            { asksToRun = false }, isHarmful = false,
        ) { run() }
    }
}

private fun dayText(time: Instant) =
    DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withZone(ZoneId.systemDefault()).format(time.toJavaInstant())

@Composable
private fun SmartPlaylistForm(
    owner: ScriptOwner,
    isNew: Boolean,
    initial: SmartPlaylistRules,
    /** Null for everyone but an admin working on the platform's scripts. */
    initialFilters: ScriptFilters?,
    onDismiss: () -> Unit,
    onSave: suspend (SmartPlaylistRules, ScriptFilters?) -> Unit,
) {
    var filters by rememberSaveable { mutableStateOf(initialFilters) }
    var name by rememberSaveable { mutableStateOf(initial.name) }
    var description by rememberSaveable { mutableStateOf(initial.description) }
    var sort by rememberSaveable { mutableStateOf(initial.sort) }
    var timeframe by rememberSaveable { mutableStateOf(initial.timeframe) }
    var clipLimit by rememberSaveable { mutableStateOf(initial.clipLimit) }
    var schedule by rememberSaveable { mutableStateOf(initial.schedule) }
    var isActive by rememberSaveable { mutableStateOf(initial.isActive) }
    var retentionDays by rememberSaveable { mutableStateOf(initial.retentionDays) }
    var titleTemplate by rememberSaveable { mutableStateOf(initial.titleTemplate) }
    var visibility by rememberSaveable { mutableStateOf(initial.visibility) }

    FormDialog(
        if (isNew) "New ${owner.noun}" else "Edit ${owner.noun}", if (isNew) "Create" else "Save",
        "Couldn't save the ${owner.noun}.", isComplete = name.isNotBlank(), onDismiss,
        onSave = {
            onSave(
                SmartPlaylistRules(
                    name.trim(), description.trim(), sort, timeframe, clipLimit, visibility, isActive, schedule,
                    retentionDays, titleTemplate.trim(),
                ),
                filters,
            )
        },
        explain = { it.complaint },
    ) {
        FormField("Name", name, { name = it }, limit = 100)
        FormField("Description (optional)", description, { description = it }, limit = 500, isLong = true)
        FormHeading("What goes in")
        filters?.let { current ->
            ChoiceRow("Strategy", ScriptStrategy.entries.map { it.id }, current.strategy, ScriptStrategy::titleOf) {
                filters = current.copy(strategy = it)
            }
        }
        if ((filters?.strategy ?: "standard") == "standard") {
            ChoiceRow("Which clips", SmartPlaylist.Sort.entries, sort, SmartPlaylist.Sort::title) { sort = it }
            ChoiceRow("From", SmartPlaylist.Timeframe.entries, timeframe, SmartPlaylist.Timeframe::title) { timeframe = it }
        }
        ChoiceRow("How many", withCurrent(listOf(10, 20, 30, 50, 100), initial.clipLimit), clipLimit, Int::toString) { clipLimit = it }
        filters?.let { current ->
            ScriptStrategy.entries.find { it.id == current.strategy }?.let {
                Text(it.about, color = Theme.textSecondary, style = Theme.body)
            }
            ScriptFilterFields(current, isNew) { filters = it }
        }
        FormHeading("When")
        ChoiceRow(
            "New playlist",
            if (owner == ScriptOwner.Platform) SmartPlaylist.Schedule.entries
            else (SmartPlaylist.Schedule.offered + initial.schedule).distinct(),
            schedule, SmartPlaylist.Schedule::title,
        ) { schedule = it }
        ChoiceRow("Keep each for", withCurrent(listOf(7, 30, 90, 365), initial.retentionDays), retentionDays, { count(it, "day") }) {
            retentionDays = it
        }
        SwitchRow("Turned on", "While it's off, it makes no playlists.", isActive) { isActive = it }
        FormField("Playlist title (optional)", titleTemplate, { titleTemplate = it }, limit = 200)
        Text(
            "Without one, playlists are called \"Name • Date\". You can use {name}, {date}, {day}, {week_start} and {month}.",
            color = Theme.textSecondary, style = Theme.body,
        )
        VisibilityChoice(visibility) { visibility = it }
    }
}

private fun withCurrent(choices: List<Int>, current: Int) = (choices + current).distinct().sorted()

suspend fun ApiClient.smartPlaylists(owner: ScriptOwner = ScriptOwner.Member): List<SmartPlaylist> =
    get<Envelope<List<SmartPlaylist>?>>(owner.path).data.orEmpty()

/** The API only has the list. */
suspend fun ApiClient.smartPlaylist(id: String, owner: ScriptOwner = ScriptOwner.Member): SmartPlaylist =
    smartPlaylists(owner).find { it.id == id } ?: throw ApiError.Server(404, null, null)

suspend fun ApiClient.createSmartPlaylist(
    rules: SmartPlaylistRules, owner: ScriptOwner = ScriptOwner.Member, filters: ScriptFilters? = null,
): SmartPlaylist = send<Envelope<SmartPlaylist>>(Method.POST, owner.path, rules.body(filters)).data

suspend fun ApiClient.updateSmartPlaylist(
    id: String, rules: SmartPlaylistRules, owner: ScriptOwner = ScriptOwner.Member, filters: ScriptFilters? = null,
) {
    text(Method.PUT, "${owner.path}/$id", rules.body(filters))
}

/** Makes a playlist from the rules now. */
suspend fun ApiClient.runSmartPlaylist(id: String, owner: ScriptOwner = ScriptOwner.Member): SavedPlaylist =
    send<Envelope<SavedPlaylist>>(Method.POST, "${owner.path}/$id/generate").data

/** The rules everyone has, with an admin's filters beside them. */
private fun SmartPlaylistRules.body(filters: ScriptFilters?) =
    JsonObject(json.encodeToJsonElement(this).jsonObject + filters?.body().orEmpty())
