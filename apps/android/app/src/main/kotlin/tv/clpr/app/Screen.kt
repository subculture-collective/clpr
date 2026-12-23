package tv.clpr.app

import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.lifecycle.viewmodel.compose.viewModel

/** A title bar over [content]. A screen opened from another has [onBack]. */
@Composable
fun Screen(
    title: String,
    onBack: (() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
    content: @Composable (Modifier) -> Unit,
) {
    Scaffold(topBar = { TitleBar(title, onBack, actions) }) { content(Modifier.padding(it).consumeWindowInsets(it)) }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TitleBar(title: String, onBack: (() -> Unit)?, actions: @Composable RowScope.() -> Unit = {}) {
    TopAppBar(
        title = {
            Text(
                title, Modifier.semantics { heading() }, maxLines = 1, overflow = TextOverflow.Ellipsis,
                style = if (onBack == null) Theme.rank else Theme.title,
            )
        },
        navigationIcon = { if (onBack != null) BackButton(onBack) },
        actions = actions,
    )
}

@Composable
fun BackButton(onClick: () -> Unit) {
    IconButton(onClick) { Icon(painterResource(R.drawable.ic_back), "Back", tint = Theme.textPrimary) }
}

@Composable
fun ClipList(
    emptyTitle: String,
    emptyAdvice: String,
    modifier: Modifier = Modifier,
    onOpen: (Clip) -> Unit,
    showsRanks: Boolean = false,
    fetch: suspend (page: Int) -> Page<Clip, Int>,
) = ClipList(
    viewModel { PagedListModel(Clip::id) { page: Int? -> fetch(page ?: 1) } },
    ListCopy("clips", emptyTitle, emptyAdvice), modifier, onOpen, showsRanks,
)

@Composable
fun ClipList(
    model: PagedListModel<Clip, *>,
    copy: ListCopy,
    modifier: Modifier = Modifier,
    onOpen: (Clip) -> Unit,
    showsRanks: Boolean = false,
    header: (@Composable () -> Unit)? = null,
    emptyAction: @Composable () -> Unit = {},
) = PagedList(model, copy, modifier, header = header, emptyAction = emptyAction) { index, clip ->
    ClipRow(clip, rank = if (showsRanks) index + 1 else null) { onOpen(clip) }
}
