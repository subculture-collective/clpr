package tv.clpr.app

import android.content.Context
import android.content.Intent
import androidx.annotation.DrawableRes
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.layout
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import coil3.compose.AsyncImage
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** The one main thing to do on a screen. */
@Composable
fun PrimaryButton(
    text: String, modifier: Modifier = Modifier, enabled: Boolean = true, isWorking: Boolean = false, onClick: () -> Unit,
) {
    // Material's own disabled text is too faint to read.
    val colors = ButtonDefaults.buttonColors(
        disabledContainerColor = Theme.surface, disabledContentColor = Theme.textSecondary,
    )
    Button(onClick, modifier.fillMaxWidth().heightIn(min = 48.dp), enabled && !isWorking, RectangleShape, colors) {
        if (isWorking) {
            CircularProgressIndicator(
                Modifier.size(24.dp).semantics { contentDescription = "Working" }, color = Theme.textSecondary,
            )
        } else {
            Text(text, style = Theme.title, textAlign = TextAlign.Center)
        }
    }
}

/** Another thing to do, with an outline. */
@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val color = if (enabled) Theme.link else Theme.textTertiary
    OutlinedButton(
        onClick, modifier.fillMaxWidth().heightIn(min = 48.dp), enabled, RectangleShape, border = BorderStroke(1.dp, color),
    ) { Text(text, color = color, style = Theme.title, textAlign = TextAlign.Center) }
}

/** A picture to tap, named [label] for people who can't see it. */
@Composable
fun ActionButton(
    label: String, @DrawableRes icon: Int, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit,
) {
    IconButton(onClick, modifier, enabled) {
        Icon(painterResource(icon), label, tint = if (enabled) Theme.link else Theme.textTertiary)
    }
}

/** Widens a row of [ActionButton]s by the space inside them, so their pictures line up with the text around it. */
fun Modifier.intoMargins() = layout { measurable, constraints ->
    val space = 12.dp.roundToPx()
    val width = constraints.maxWidth + 2 * space
    val row = measurable.measure(constraints.copy(minWidth = 0, maxWidth = width))
    layout(constraints.maxWidth, row.height) { row.place(-space, 0) }
}

/** A button with three dots that opens [items]. */
@Composable
fun OverflowMenu(label: String, tint: Color = Theme.textPrimary, items: @Composable (close: () -> Unit) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        IconButton({ isOpen = true }) { Icon(painterResource(R.drawable.ic_more), label, tint = tint) }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) { items { isOpen = false } }
    }
}

@Composable
fun MenuItem(title: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    DropdownMenuItem(text = { Text(title, style = Theme.body) }, onClick = onClick, modifier = modifier)
}

/** A row that opens on a tap and shows [menu] when held. [label] is all that screen readers say. */
@Composable
fun MenuRow(
    label: String,
    menu: (@Composable (close: () -> Unit) -> Unit)?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    var isOpen by remember { mutableStateOf(false) }
    val hold = if (menu == null) null else ({ isOpen = true })
    Box {
        Box(
            Modifier.fillMaxWidth()
                .combinedClickable(onLongClickLabel = hold?.let { "More options" }, onLongClick = hold, onClick = onClick)
                .then(modifier).clearAndSetSemantics { contentDescription = label },
            content = content,
        )
        if (menu != null) {
            DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) { menu { isOpen = false } }
        }
    }
}

/** A few choices side by side, under the title. */
@Composable
fun <Choice> SegmentPicker(choices: List<Choice>, chosen: Choice, name: (Choice) -> String, onChoose: (Choice) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(16.dp)) {
        choices.forEach { choice ->
            SegmentedButton(choice == chosen, { onChoose(choice) }, RectangleShape, icon = {}) {
                Text(name(choice), style = Theme.body)
            }
        }
    }
}

/** A text box that takes at most [limit] characters. */
@Composable
fun FormField(
    title: String,
    value: String,
    onChange: (String) -> Unit,
    limit: Int,
    modifier: Modifier = Modifier,
    isLong: Boolean = false,
    keyboard: KeyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
) {
    OutlinedTextField(
        value, { onChange(it.take(limit)) }, modifier.fillMaxWidth(), textStyle = Theme.body,
        label = { Text(title, style = Theme.body) }, keyboardOptions = keyboard, singleLine = !isLong,
        minLines = if (isLong) 3 else 1, maxLines = if (isLong) 8 else 1, shape = RectangleShape,
    )
}

/** Asks before something that is hard to undo, or that needs an explanation first. */
@Composable
fun ConfirmDialog(
    title: String, detail: String?, confirm: String, onDismiss: () -> Unit, isHarmful: Boolean = true, onConfirm: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton({ onDismiss(); onConfirm() }) { Text(confirm, color = if (isHarmful) Theme.warning else Theme.link, style = Theme.title) }
        },
        dismissButton = { TextButton(onDismiss) { Text("Cancel", color = Theme.link, style = Theme.title) } },
        title = { Text(title, style = Theme.title) },
        text = detail?.let { { Text(it, style = Theme.body) } },
        shape = RectangleShape,
        containerColor = Theme.surface,
    )
}

@Composable
fun Avatar(url: String?, name: String, size: Dp = 40.dp) {
    Box(
        Modifier.size(size).clip(CircleShape).background(Theme.surface).clearAndSetSemantics {}, Alignment.Center,
    ) {
        Text(name.take(1).uppercase(), color = Theme.textSecondary, style = Theme.title)
        AsyncImage(url, contentDescription = null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

/** Loads one thing, unless it starts with [initial]. Screens that edit it change [value]. */
class LoadedModel<T : Any>(initial: T? = null, private val fetch: suspend () -> T) : ViewModel() {
    var value by mutableStateOf(initial)
    var error by mutableStateOf<ApiError?>(null)
        private set
    var isRefreshing by mutableStateOf(false)
        private set
    private var job: Job? = null

    init {
        if (initial == null) reload()
    }

    /** A quiet reload doesn't show that it is running. */
    fun reload(isQuiet: Boolean = false) {
        job?.cancel()
        error = null
        isRefreshing = value != null && !isQuiet
        job = viewModelScope.launch {
            try {
                value = fetch()
            } catch (failure: ApiError) {
                error = failure
            }
            isRefreshing = false
        }
    }
}

/** Shows what [model] loaded, or says why it couldn't. [items] is lowercase and plural: "settings". */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <T : Any> Loaded(
    model: LoadedModel<T>, items: String, modifier: Modifier = Modifier, content: @Composable (T) -> Unit,
) {
    val value = model.value
    val error = model.error
    val session = LocalSession.current
    LaunchedEffect(error) { if (value != null && error != null) session.show(error, "Couldn't refresh.") }
    Box(modifier.fillMaxSize().background(Theme.background)) {
        when {
            value != null -> PullToRefreshBox(model.isRefreshing, { model.reload() }, Modifier.fillMaxSize()) { content(value) }
            error == null -> Loading("Loading $items", Modifier.align(Alignment.Center))
            else -> Message(error.title(items), error.advice) { if (!error.isMissing) RetryButton { model.reload() } }
        }
    }
}

/** Calls [reload] when [part] of the library has changed since this screen last showed it. */
@Composable
fun ReloadAfterChanges(part: LibraryPart, reload: () -> Unit) {
    val version = LocalSession.current.changes(part)
    var seen by rememberSaveable { mutableIntStateOf(version) }
    LaunchedEffect(version) {
        if (version == seen) return@LaunchedEffect
        seen = version
        reload()
    }
}

/** Opens Android's own choice of apps to send [link] with. */
fun Context.share(link: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, link)
    startActivity(Intent.createChooser(send, null))
}

/** Shows the session's short messages and reads them out. */
@Composable
fun NoticeBar(session: Session, modifier: Modifier = Modifier) {
    val notice = session.notice ?: return
    LaunchedEffect(notice) {
        delay(4_000)
        if (session.notice === notice) session.notice = null
    }
    val color = if (notice.isProblem) Theme.warning else Theme.textPrimary
    Text(
        notice.text,
        modifier.padding(16.dp).background(Theme.surface)
            .border(1.dp, if (notice.isProblem) Theme.warning else Theme.border)
            .clickable(onClickLabel = "Dismiss") { session.notice = null }
            .padding(16.dp, 12.dp).semantics { liveRegion = LiveRegionMode.Polite },
        color, style = Theme.body,
    )
}
