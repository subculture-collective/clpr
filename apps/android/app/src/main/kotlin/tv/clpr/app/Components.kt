package tv.clpr.app

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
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
            Text(text, style = Theme.title)
        }
    }
}

/** Another thing to do, with an outline. */
@Composable
fun SecondaryButton(text: String, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    val color = if (enabled) Theme.link else Theme.textTertiary
    OutlinedButton(
        onClick, modifier.fillMaxWidth().heightIn(min = 48.dp), enabled, RectangleShape, border = BorderStroke(1.dp, color),
    ) { Text(text, color = color, style = Theme.title) }
}

/** Asks before something that is hard to undo. */
@Composable
fun ConfirmDialog(title: String, detail: String?, confirm: String, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = {
            TextButton({ onDismiss(); onConfirm() }) { Text(confirm, color = Theme.warning, style = Theme.title) }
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

/** Loads one thing. Screens that edit it change [value]. */
class LoadedModel<T : Any>(private val fetch: suspend () -> T) : ViewModel() {
    var value by mutableStateOf<T?>(null)
    var error by mutableStateOf<ApiError?>(null)
        private set
    var isRefreshing by mutableStateOf(false)
        private set
    private var job: Job? = null

    init {
        reload()
    }

    fun reload() {
        job?.cancel()
        error = null
        isRefreshing = value != null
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
    Box(modifier.fillMaxSize().background(Theme.background)) {
        when {
            value != null -> PullToRefreshBox(model.isRefreshing, model::reload, Modifier.fillMaxSize()) { content(value) }
            error == null -> Loading("Loading $items", Modifier.align(Alignment.Center))
            else -> Message(error.title(items), error.advice) { if (!error.isMissing) RetryButton(model::reload) }
        }
    }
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
