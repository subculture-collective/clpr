package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Clock
import kotlin.time.Instant
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.conflate
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

/** A streamer's room, where clips that chat posts wait to be played. */
@Serializable
data class ClipRoom(
    val id: String,
    val twitchChannel: String,
    val approvalMode: String,
    val isActive: Boolean,
    val submissionsOpen: Boolean,
    val submissionsCloseAt: Instant? = null,
    val lastListenerError: String? = null,
) {
    fun isTaking(now: Instant) = submissionsOpen && (submissionsCloseAt?.let { it > now } ?: true)

    /** "Submissions open · 9:05". */
    fun submissions(now: Instant): String {
        if (!isTaking(now)) return "Submissions closed"
        val closes = submissionsCloseAt ?: return "Submissions open until closed"
        val left = ((closes - now).inWholeMilliseconds + 999) / 1000
        return "Submissions open · ${left / 60}:${"${left % 60}".padStart(2, '0')}"
    }
}

@Serializable
data class RoomItem(
    val id: String,
    /** Missing until clpr has imported the clip. */
    val clip: Clip? = null,
    val sourceUrl: String,
    val sourceType: String,
    val position: Int? = null,
    val twitchUsername: String? = null,
    val messageText: String? = null,
    val skipReason: String? = null,
    val detectedAt: Instant,
) {
    val title get() = clip?.title ?: "Awaiting clip import"

    /** "Twitch link · @viewer". */
    val from get() = listOfNotNull(
        if (sourceType == "twitch") "Twitch link" else "Clpr link", twitchUsername?.let { "@$it" },
    ).joinToString(" · ")

    val skipped
        get() = when (skipReason) {
            "clip_not_imported" -> "Clpr could not import this clip."
            "clip_unavailable" -> "This clip was removed or is not available."
            else -> "This link could not be added."
        }
}

@Serializable
data class RoomContents(
    val room: ClipRoom,
    val pendingItems: List<RoomItem>? = null,
    val approvedItems: List<RoomItem>? = null,
    val skippedItems: List<RoomItem>? = null,
    val rejectedItems: List<RoomItem>? = null,
) {
    val pending get() = pendingItems.orEmpty()
    val skipped get() = skippedItems.orEmpty()
    val rejected get() = rejectedItems.orEmpty()

    /** In the order they play. */
    val approved get() = approvedItems.orEmpty().sortedWith(compareBy({ it.position ?: Int.MAX_VALUE }, { it.detectedAt }))
}

/** Whether Twitch lets clpr do what a room needs. */
@Serializable
data class RoomAccess(val botAuthorized: Boolean? = null, val clipDownloadAuthorized: Boolean? = null) {
    val canListen get() = botAuthorized == true && clipDownloadAuthorized == true
}

/** Why the room refused, when it is something to say. */
val ApiError.roomRefusal: String?
    get() = when {
        this is ApiError.RateLimited -> "Too many requests. Wait a minute, then try again."
        this !is ApiError.Server -> null
        else -> when (code) {
            "TWITCH_CHANNEL_MISMATCH" -> "You can only start the listener in your own Twitch channel."
            "TWITCH_AUTH_REQUIRED" -> "Connect your Twitch account before you start the listener."
            "TWITCH_BOT_AUTH_REQUIRED" -> "Authorize the clpr bot for your channel before you start the listener."
            "TWITCH_CLIP_DOWNLOAD_AUTH_REQUIRED" ->
                "Allow clpr to download your Twitch clips before you start the listener."
            "TWITCH_BOT_NOT_CONFIGURED" -> "The clpr Twitch bot is not set up on this server. Try again later."
            else -> message
        }
    }

suspend fun ApiClient.clipRoom(channel: String): RoomContents =
    get<Envelope<RoomContents>>("streamer-clip-rooms/$channel").data

suspend fun ApiClient.roomAccess(): RoomAccess = get("twitch/auth/status")

suspend fun ApiClient.setListening(channel: String, listening: Boolean) {
    text(Method.POST, "streamer-clip-rooms/$channel/${if (listening) "start" else "stop"}")
}

/** [minutes] closes them by itself; without it they stay open. */
suspend fun ApiClient.setSubmissions(channel: String, open: Boolean, minutes: Int? = null) {
    val body = buildJsonObject {
        put("enabled", open)
        if (minutes != null) put("duration_minutes", minutes)
    }
    text(Method.PUT, "streamer-clip-rooms/$channel/submissions", body)
}

/** Rejecting an approved clip takes it out; approving a rejected one brings it back. */
suspend fun ApiClient.decide(item: String, room: String, approve: Boolean) {
    text(Method.POST, "streamer-clip-rooms/$room/items/$item/${if (approve) "approve" else "reject"}")
}

suspend fun ApiClient.order(items: List<String>, room: String) {
    val body = buildJsonObject { putJsonArray("item_ids") { items.forEach { add(it) } } }
    text(Method.PUT, "streamer-clip-rooms/$room/items/order", body)
}

/**
 * Emits when the connection to [room] opens and for each message, and ends with the connection.
 * It also ends when there is no session to connect with.
 */
private fun ApiClient.roomChanges(room: String): Flow<Unit> = callbackFlow {
    val socket = webSocket("streamer-clip-rooms/$room/ws", object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            trySend(Unit)
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            trySend(Unit)
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            close()
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            close()
        }
    })
    awaitClose { socket.cancel() }
}.catch { if (it !is ApiError) throw it }

private fun Modifier.named(name: String) = semantics { contentDescription = name }

private enum class LiveLink(val text: String) {
    Connecting("Connecting"),
    Live("Live sync"),
    Issue("Sync issue, refreshing now and then"),
}

private data class RoomScreenContents(val room: RoomContents, val access: RoomAccess?)

@Composable
fun ClipRoomScreen(channel: String, nav: Navigator) {
    val api = nav.api
    val model = viewModel {
        LoadedModel {
            coroutineScope {
                // Without this the room still shows; only starting the listener needs it.
                val access = async {
                    try {
                        api.roomAccess()
                    } catch (_: ApiError) {
                        null
                    }
                }
                RoomScreenContents(api.clipRoom(channel), access.await())
            }
        }
    }
    val context = LocalContext.current
    var link by remember { mutableStateOf(LiveLink.Connecting) }
    var isReordering by rememberSaveable { mutableStateOf(false) }
    val room = model.value?.room?.room?.id
    val lifecycle = LocalLifecycleOwner.current.lifecycle

    // The socket closes in the background and when the screen goes away.
    LaunchedEffect(room, lifecycle) {
        if (room == null) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            var attempt = 0
            while (true) {
                link = LiveLink.Connecting
                api.roomChanges(room).conflate().collect {
                    link = LiveLink.Live
                    attempt = 0
                    model.reload(isQuiet = true)
                }
                link = LiveLink.Issue
                delay(minOf(1L shl minOf(attempt, 5), 30) * 1_000)
                attempt += 1
                model.reload(isQuiet = true)
            }
        }
    }

    Screen("Clip room", nav::back, actions = {
        // The room on the website, for a computer that is on stream.
        ActionButton("Share room link", R.drawable.ic_share) { context.share(Website.clipRoom(channel)) }
        if (isReordering || (model.value?.room?.approved?.size ?: 0) > 1) {
            TextButton({ isReordering = !isReordering }) {
                Text(if (isReordering) "Done" else "Reorder", color = Theme.link, style = Theme.title)
            }
        }
    }) { modifier ->
        Loaded(model, "the clip room", modifier) { contents ->
            Room(channel, contents, link, isReordering, model, nav)
        }
    }
}

@Composable
private fun Room(
    channel: String,
    contents: RoomScreenContents,
    link: LiveLink,
    isReordering: Boolean,
    model: LoadedModel<RoomScreenContents>,
    nav: Navigator,
) {
    val session = LocalSession.current
    val api = nav.api
    var isWorking by remember { mutableStateOf(false) }
    val room = contents.room.room
    // What a drag shows before the server has the new order.
    var playing by remember(contents.room) { mutableStateOf(contents.room.approved) }
    val list = rememberLazyListState()

    /** Sends a change, then shows the room as the server has it. */
    fun change(failure: String, request: suspend () -> Unit) {
        isWorking = true
        session.send {
            try {
                request()
            } catch (error: ApiError) {
                error.roomRefusal?.let { session.show(it, isProblem = true) } ?: session.show(error, failure)
                // The reload may bring back the same room, which wouldn't undo the drag.
                playing = contents.room.approved
            }
            model.reload(isQuiet = true)
            isWorking = false
        }
    }

    fun decide(item: RoomItem, approve: Boolean) =
        change("Couldn't ${if (approve) "approve" else "reject"} the clip.") { api.decide(item.id, room.id, approve) }

    fun save() = change("Couldn't save the new order.") { api.order(playing.map { it.id }, room.id) }

    val dragging = rememberRowDragging(
        list,
        onMove = { id, to -> playing = playing.moved(playing.indexOfFirst { it.id == id }, playing.indexOfFirst { it.id == to }) },
        onDrop = { save() },
    )

    LazyColumn(state = list) {
        item("status") {
            Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
                FormHeading(if (room.isActive) "Listener active" else "Listener stopped")
                Note("@${room.twitchChannel} · ${if (room.approvalMode == "auto") "Clips are approved automatically" else "You approve each clip"}")
                Note(link.text)
                room.lastListenerError?.takeIf { it.isNotEmpty() }?.let {
                    Text("Listener issue", color = Theme.warning, style = Theme.title)
                    Note(it)
                }
                if (contents.access != null && !contents.access.canListen) {
                    val uriHandler = LocalUriHandler.current
                    Note("Let clpr watch your Twitch chat. Twitch asks you to allow the bot, which only queues clip links that viewers post, and clip downloads. Do that once on clpr.tv.")
                    SecondaryButton("Authorize on clpr.tv") { uriHandler.openUri(Website.clipRoom(channel)) }
                }
                val listen = { listening: Boolean ->
                    change("Couldn't ${if (listening) "start" else "stop"} the listener.") { api.setListening(channel, listening) }
                }
                if (room.isActive) {
                    SecondaryButton("Stop listener", enabled = !isWorking) { listen(false) }
                } else {
                    PrimaryButton("Start listener", enabled = contents.access?.canListen == true, isWorking = isWorking) {
                        listen(true)
                    }
                }
            }
        }
        item("submissions") {
            Submissions(room, isWorking) { open, minutes ->
                change("Couldn't update submissions.") { api.setSubmissions(channel, open, minutes) }
            }
        }
        item("pending heading") {
            Column(Modifier.padding(16.dp), Arrangement.spacedBy(4.dp)) {
                FormHeading("Pending approvals (${contents.room.pending.size})")
                Note("Clips caught from Twitch chat before they reach playback.")
                if (contents.room.pending.isEmpty()) Note("No clips waiting for approval.")
            }
        }
        items(contents.room.pending, { "pending ${it.id}" }) { item ->
            Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
                Details(item)
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    PrimaryButton("Approve", Modifier.weight(1f).named("Approve ${item.title}")) { decide(item, true) }
                    SecondaryButton("Reject", Modifier.weight(1f).named("Reject ${item.title}")) { decide(item, false) }
                }
            }
            HorizontalDivider(color = Theme.border)
        }
        item("approved heading") {
            Column(Modifier.padding(16.dp), Arrangement.spacedBy(4.dp)) {
                FormHeading("Approved (${playing.size})")
                if (playing.isEmpty()) {
                    Note("Waiting for the first approved clip. Start the listener, then open submissions for as long as you want.")
                }
            }
        }
        if (isReordering) {
            itemsIndexed(playing, { _, it -> it.id }, { _, _ -> MOVABLE }) { index, item ->
                EditableRow(
                    item.id, item.title, item.from, dragging,
                    onStep = {
                        playing = playing.moved(index, index + it)
                        save()
                    },
                    onRemove = { decide(item, false) },
                )
            }
        } else {
            items(playing, { it.id }) { item ->
                val clip = item.clip
                if (clip == null) {
                    Column(Modifier.padding(16.dp)) { Details(item) }
                } else {
                    LinkRow(
                        item.title, item.from, image = clip.picture,
                        menu = { close -> MenuItem("Remove") { close(); decide(item, false) } },
                    ) {
                        val clips = playing.mapNotNull { it.clip }
                        nav.play(
                            PlaybackRoute("Clip room", null, clips.indexOfFirst { it.id == clip.id }, room = channel),
                            clips.map { PlaybackEntry(it) },
                        )
                    }
                }
                HorizontalDivider(color = Theme.border)
            }
        }
        if (contents.room.skipped.isNotEmpty()) {
            item("skipped heading") { FormHeading("Skipped by listener", Modifier.padding(horizontal = 16.dp)) }
            items(contents.room.skipped, { "skipped ${it.id}" }) { item ->
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(4.dp)) {
                    Details(item)
                    Note(item.skipped)
                }
            }
        }
        if (contents.room.rejected.isNotEmpty()) {
            item("rejected heading") { FormHeading("Rejected", Modifier.padding(horizontal = 16.dp)) }
            items(contents.room.rejected, { "rejected ${it.id}" }) { item ->
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
                    Details(item)
                    SecondaryButton("Restore", Modifier.named("Restore ${item.title}")) { decide(item, true) }
                }
            }
        }
    }
}

@Composable
private fun Submissions(room: ClipRoom, isWorking: Boolean, onSet: (open: Boolean, minutes: Int?) -> Unit) {
    var now by remember { mutableLongStateOf(Clock.System.now().toEpochMilliseconds()) }
    LaunchedEffect(room.submissionsCloseAt) {
        while (room.submissionsCloseAt != null) {
            now = Clock.System.now().toEpochMilliseconds()
            delay(1_000)
        }
    }
    val at = Instant.fromEpochMilliseconds(now)
    var minutes by rememberSaveable { mutableStateOf("10") }
    val length = minutes.toIntOrNull()?.takeIf { it in 1..1440 }
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
        FormHeading("Viewer submissions")
        Text(room.submissions(at), color = Theme.textPrimary, style = Theme.body)
        when {
            !room.isActive -> Note("Start the listener first.")
            room.isTaking(at) -> SecondaryButton("Close submissions", enabled = !isWorking) { onSet(false, null) }
            else -> {
                FormField(
                    "Minutes", minutes, { minutes = it.filter(Char::isDigit) }, 4,
                    keyboard = KeyboardOptions(keyboardType = KeyboardType.Number),
                )
                PrimaryButton("Start timer", enabled = length != null && !isWorking) { onSet(true, length) }
                SecondaryButton("Open until closed", enabled = !isWorking) { onSet(true, null) }
            }
        }
    }
}

@Composable
private fun Details(item: RoomItem) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(item.title, color = Theme.textPrimary, style = Theme.title)
        Text(item.from, color = Theme.textTertiary, style = Theme.data)
        item.messageText?.takeIf { it.isNotEmpty() }?.let { Note(it) }
        if (item.clip == null) {
            val uriHandler = LocalUriHandler.current
            TextButton({ uriHandler.openUri(item.sourceUrl) }) { Text(item.sourceUrl, color = Theme.link, style = Theme.body) }
        }
    }
}
