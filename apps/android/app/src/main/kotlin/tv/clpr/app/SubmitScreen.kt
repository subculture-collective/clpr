package tv.clpr.app

import android.net.Uri
import android.provider.OpenableColumns
import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import coil3.compose.AsyncImage
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

/** The submit screen. [shared] is text another app sent here. */
@Serializable
data class SubmitRoute(val shared: String? = null)

/** Where the open submit screen finds text that another app sent after it opened. */
const val SHARED_LATER = "sharedLater"

@Serializable
data object SubmissionsRoute

fun NavGraphBuilder.submissionScreens(nav: Navigator) {
    composable<SubmitRoute> { entry ->
        val drafts = DraftStore(LocalContext.current.applicationContext)
        val shared = entry.toRoute<SubmitRoute>().shared
        val model = viewModel { SubmitModel(nav.api, drafts.load(), drafts::save, shared) }
        val session = LocalSession.current
        val later by entry.savedStateHandle.getStateFlow<String?>(SHARED_LATER, null).collectAsStateWithLifecycle()
        LaunchedEffect(later) {
            val text = later ?: return@LaunchedEffect
            entry.savedStateHandle[SHARED_LATER] = null
            if (!model.take(text)) session.show("Share it again once this clip is sent.", isProblem = true)
        }
        SubmitScreen(
            model,
            nav::back,
            onOpenClip = { nav.open(ClipRoute(it)) },
            onOpenSubmissions = { nav.open(SubmissionsRoute) },
        )
    }
    composable<SubmissionsRoute> { SubmissionsScreen(nav.api, nav::back) { nav.open(ClipRoute(it)) } }
}

/** The way to submit from a title bar. */
@Composable
fun SubmitButton(onClick: () -> Unit) {
    IconButton(onClick) { Icon(painterResource(R.drawable.ic_add), "Submit a clip", tint = Theme.textPrimary) }
}

/** What a screen that needs an account shows to someone without one. [purpose] completes "Sign in to …". */
@Composable
fun SignInInvitation(text: String, purpose: String, modifier: Modifier = Modifier) {
    val session = LocalSession.current
    Column(modifier.verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(12.dp)) {
        Text(text, color = Theme.textSecondary, style = Theme.body)
        PrimaryButton("Sign in with Twitch") { session.prompt = Session.Prompt(purpose) }
    }
}

@Composable
fun SubmitScreen(
    model: SubmitModel,
    onBack: () -> Unit,
    onOpenClip: (id: String) -> Unit,
    onOpenSubmissions: () -> Unit,
) {
    val session = LocalSession.current
    var asksToStop by rememberSaveable { mutableStateOf(false) }
    // Leaving would lose the upload, so ask first.
    BackHandler(model.isUploading) { asksToStop = true }
    Screen("Submit a clip", { if (model.isUploading) asksToStop = true else onBack() }) { modifier ->
        val sent = model.sent
        when {
            !session.isSignedIn -> SignInInvitation(
                "Sign in to submit a clip. What you have typed stays on this device.", "submit a clip", modifier,
            )
            sent != null -> Submitted(sent, modifier, onOpenClip, onOpenSubmissions, model::submitAnother)
            else -> SubmitForm(model, modifier, onOpenClip, onOpenSubmissions)
        }
    }
    model.offered?.let { link ->
        ConfirmDialog(
            "Start over with the shared clip?", "What you typed about the other clip will be lost.", "Start over",
            model::keepDraft,
        ) { model.startOver(link) }
    }
    if (asksToStop) {
        ConfirmDialog("Stop the upload?", null, "Stop upload", { asksToStop = false }) {
            model.cancelUpload()
            onBack()
        }
    }
}

@Composable
private fun SubmitForm(
    model: SubmitModel,
    modifier: Modifier,
    onOpenClip: (String) -> Unit,
    onOpenSubmissions: () -> Unit,
) {
    val draft = model.draft
    val isLink = model.source == Source.Link
    val enabled = !model.isSending
    var asksToClear by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(draft.link) { model.lookUp() }
    Column(
        modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(16.dp),
        Arrangement.spacedBy(16.dp),
    ) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            Source.entries.forEach { source ->
                SegmentedButton(source == model.source, { model.choose(source) }, RectangleShape, enabled = enabled, icon = {}) {
                    Text(source.label, style = Theme.body)
                }
            }
        }
        if (isLink) {
            Field(
                "Clip link", draft.link, "A Twitch, Kick, TikTok or YouTube clip.", enabled,
                KeyboardType.Uri, button = { PasteButton(enabled) { text -> model.edit { it.copy(link = text) } } },
            ) { value -> model.edit { it.copy(link = value) } }
            Preview(model.check, onOpenClip)
        } else {
            VideoChoice(model, enabled)
        }
        Field(
            "Title", draft.title,
            when {
                draft.titleIsTooShort -> "Use at least 3 characters, or leave it empty."
                isLink -> "Optional. Leave it empty to keep the clip's own."
                else -> "Optional. Without one, the file name is used."
            },
            enabled, isError = draft.titleIsTooShort,
        ) { value -> model.edit { it.copy(title = value) } }
        Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp)
                .toggleable(draft.isMature, enabled, Role.Switch) { value -> model.edit { it.copy(isMature = value) } },
            Arrangement.SpaceBetween, Alignment.CenterVertically,
        ) {
            Text("Mature content", Modifier.weight(1f), Theme.textPrimary, style = Theme.body)
            Switch(draft.isMature, null, enabled = enabled)
        }
        Field("Why is it worth watching? (optional)", draft.reason, null, enabled) { value ->
            model.edit { it.copy(reason = value) }
        }
        if (isLink) Tags(model, enabled)
        model.problem?.let { Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, Theme.warning, style = Theme.body) }
        if (model.isUploading) {
            val percent = (model.progress * 100).roundToInt()
            LinearProgressIndicator({ model.progress }, Modifier.fillMaxWidth(), Theme.link)
            Text(
                if (percent < 100) "Uploading, $percent%. Keep clpr open." else "Finishing. Keep clpr open.",
                color = Theme.textSecondary, style = Theme.body,
            )
            TextButton(model::cancelUpload) { Text("Cancel upload", color = Theme.warning, style = Theme.title) }
        }
        PrimaryButton("Submit clip", enabled = model.canSubmit, isWorking = model.isSending, onClick = model::send)
        if (draft != SubmissionDraft() && enabled) {
            TextButton({ asksToClear = true }, Modifier.align(Alignment.CenterHorizontally)) {
                Text("Clear draft", color = Theme.link, style = Theme.title)
            }
        }
        RecentSubmissions(LocalSession.current.api, onOpenSubmissions)
    }
    if (asksToClear) {
        ConfirmDialog("Clear this draft?", null, "Clear draft", { asksToClear = false }) { model.edit { SubmissionDraft() } }
    }
}

@Composable
private fun Field(
    label: String,
    value: String,
    help: String?,
    enabled: Boolean,
    keyboard: KeyboardType = KeyboardType.Text,
    isError: Boolean = false,
    button: (@Composable () -> Unit)? = null,
    onDone: (() -> Unit)? = null,
    onChange: (String) -> Unit,
) {
    OutlinedTextField(
        value, onChange, Modifier.fillMaxWidth(), enabled,
        label = { Text(label) },
        trailingIcon = button,
        supportingText = help?.let { { Text(it) } },
        isError = isError,
        keyboardOptions = KeyboardOptions(
            keyboardType = keyboard, imeAction = if (onDone == null) ImeAction.Default else ImeAction.Done,
        ),
        keyboardActions = KeyboardActions(onDone = onDone?.let { action -> { action() } }),
        singleLine = onDone != null || keyboard == KeyboardType.Uri,
        shape = RectangleShape,
    )
}

/** Puts what was copied in the link field. */
@Composable
private fun PasteButton(enabled: Boolean, onPaste: (String) -> Unit) {
    val clipboard = LocalClipboard.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    IconButton(
        {
            scope.launch {
                val copied = clipboard.getClipEntry()?.clipData?.takeIf { it.itemCount > 0 } ?: return@launch
                copied.getItemAt(0).coerceToText(context)?.trim()?.ifEmpty { null }?.let { onPaste(it.toString()) }
            }
        },
        enabled = enabled,
    ) { Icon(painterResource(R.drawable.ic_paste), "Paste link", tint = Theme.link) }
}

@Composable
private fun Preview(check: Check, onOpenClip: (String) -> Unit) {
    when (check) {
        Check.None -> Unit
        Check.Unsupported -> Warning(ClipAddress.ADVICE)
        Check.Checking -> Loading("Checking the clip")
        is Check.NoPreview -> Warning(check.message)
        is Check.AlreadyOnClpr -> {
            Warning("This clip is already on clpr.")
            check.clipId?.let { id -> SecondaryButton("Open that clip") { onOpenClip(id) } }
        }
        is Check.Found -> Column(
            Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp),
        ) {
            val clip = check.preview
            if (clip.thumbnailUrl.isNotBlank()) Picture(clip.thumbnailUrl)
            Text(clip.title, color = Theme.textPrimary, style = Theme.title)
            Text(
                listOfNotNull(clip.streamerName.ifBlank { null }, clip.gameName?.ifBlank { null }).joinToString(" · "),
                color = Theme.textSecondary, style = Theme.body,
            )
            Text(if (clip.viewCount == 1) "1 view" else "${compact(clip.viewCount)} views", color = Theme.textTertiary, style = Theme.data)
        }
    }
}

@Composable
private fun Warning(text: String) {
    Text(text, color = Theme.warning, style = Theme.body)
}

/** A 16:9 picture. */
@Composable
fun Picture(url: String) {
    Box(Modifier.fillMaxWidth().aspectRatio(16f / 9).background(Theme.surface)) {
        AsyncImage(url, contentDescription = null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

@Composable
private fun VideoChoice(model: SubmitModel, enabled: Boolean) {
    val context = LocalContext.current.applicationContext
    val picker = rememberLauncherForActivityResult(PickVisualMedia()) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        val resolver = context.contentResolver
        model.choose(
            runCatching {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use {
                    if (!it.moveToFirst()) return@use null
                    PickedVideo(it.getString(0) ?: "video.mp4", it.getLong(1), resolver.getType(uri) ?: "video/mp4") {
                        checkNotNull(resolver.openInputStream(uri))
                    }
                }
            }.getOrNull(),
        )
    }
    val video = model.video
    SecondaryButton(if (video == null) "Choose a video" else "Choose another video", enabled = enabled) {
        picker.launch(PickVisualMediaRequest(PickVisualMedia.VideoOnly))
    }
    if (video != null) {
        Text("${video.name}, ${Formatter.formatShortFileSize(context, video.size)}", color = Theme.textPrimary, style = Theme.body)
    }
    Text(
        "MP4, MOV or WebM, up to 10 minutes and 1 GB. A moderator checks every upload before it appears.",
        color = Theme.textSecondary, style = Theme.body,
    )
}

@Composable
private fun Tags(model: SubmitModel, enabled: Boolean) {
    var text by rememberSaveable { mutableStateOf("") }
    var suggestions by remember { mutableStateOf(emptyList<ClipTag>()) }
    val tags = model.draft.tags
    val api = LocalSession.current.api
    fun add(tag: String) {
        model.edit { it.addTag(tag) }
        text = ""
    }
    LaunchedEffect(text) {
        suggestions = emptyList()
        if (text.isBlank()) return@LaunchedEffect
        delay(300)
        suggestions = try {
            api.searchTags(text.trim(), limit = 5)
        } catch (_: ApiError) {
            emptyList()
        }
    }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("Tags", Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
        tags.forEach { tag ->
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(tag, Modifier.weight(1f), Theme.textPrimary, style = Theme.body)
                IconButton({ model.edit { it.copy(tags = it.tags - tag) } }, enabled = enabled) {
                    Icon(painterResource(R.drawable.ic_clear), "Remove tag $tag", tint = Theme.textSecondary)
                }
            }
        }
        if (tags.size < 10) {
            Field("Add a tag", text, "Up to 10. Letters, numbers and hyphens.", enabled, onDone = { add(text) }) { text = it }
            suggestions.filter { it.slug !in tags }.forEach { tag ->
                TextButton({ add(tag.slug) }, Modifier.fillMaxWidth()) {
                    Text("Add ${tag.slug}", color = Theme.link, style = Theme.body)
                }
            }
        }
    }
}

@Composable
private fun Submitted(
    submission: Submission,
    modifier: Modifier,
    onOpenClip: (String) -> Unit,
    onOpenSubmissions: () -> Unit,
    onAnother: () -> Unit,
) {
    val isPublished = submission.status == "approved"
    Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(16.dp)) {
        Text("Clip submitted", Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.rank)
        Text(
            if (isPublished) "It's published." else "A moderator will check it before it appears.",
            color = Theme.textSecondary, style = Theme.body,
        )
        val clipId = submission.clipId
        if (isPublished && clipId != null) SecondaryButton("View clip") { onOpenClip(clipId) }
        SecondaryButton("My submissions", onClick = onOpenSubmissions)
        PrimaryButton("Submit another", onClick = onAnother)
    }
}
