package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

/** [items] says what the list holds, in lowercase and plural: "clips". */
data class ListCopy(val items: String, val emptyTitle: String, val emptyAdvice: String)

/** A list, optionally under [heading]s, that loads more as it scrolls and refreshes when pulled down. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <Item> PagedList(
    model: PagedListModel<Item, *>,
    copy: ListCopy,
    modifier: Modifier = Modifier,
    heading: ((Item) -> String)? = null,
    state: LazyListState = rememberLazyListState(),
    row: @Composable (index: Int, item: Item) -> Unit,
) {
    val items = model.items
    val error = model.error
    Box(modifier.fillMaxSize().background(Theme.background)) {
        when {
            error != null -> Message(error.title(copy.items), error.advice) {
                if (!error.isMissing) RetryButton(model::reload)
            }
            items == null -> Loading("Loading ${copy.items}", Modifier.align(Alignment.Center))
            else -> PullToRefreshBox(model.isRefreshing, model::reload, Modifier.fillMaxSize()) {
                if (items.isEmpty()) {
                    Message(copy.emptyTitle, copy.emptyAdvice)
                    return@PullToRefreshBox
                }
                LazyColumn(Modifier.fillMaxSize(), state) {
                    model.refreshError?.let {
                        item { Notice("Couldn't refresh. These ${copy.items} may be out of date. ${it.advice}") }
                    }
                    itemsIndexed(items, key = { _, item -> model.id(item) }) { index, item ->
                        // Items under the same heading are next to each other.
                        heading?.invoke(item)?.takeIf { index == 0 || it != heading(items[index - 1]) }?.let {
                            Text(
                                it, Modifier.fillMaxWidth().padding(16.dp, 24.dp, 16.dp, 8.dp).semantics { heading() },
                                Theme.textSecondary, style = Theme.title,
                            )
                        }
                        row(index, item)
                        HorizontalDivider(color = Theme.border)
                    }
                    if (model.next != null) item { PagingFooter(model, copy.items) }
                }
            }
        }
    }
}

@Composable
private fun PagingFooter(model: PagedListModel<*, *>, items: String) {
    Column(
        Modifier.fillMaxWidth().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        val error = model.pagingError
        if (error == null) {
            LaunchedEffect(model.next, model.isRefreshing) { model.loadNextPage() }
            Loading("Loading more $items")
        } else {
            Notice("Couldn't load more $items. ${error.advice}")
            RetryButton(model::loadNextPage)
        }
    }
}

@Composable
fun Loading(description: String, modifier: Modifier = Modifier) {
    CircularProgressIndicator(modifier.semantics { contentDescription = description }, color = Theme.link)
}

/** A whole-screen message. It scrolls, so large text stays readable and pull to refresh works. */
@Composable
fun Message(title: String, advice: String, action: @Composable () -> Unit = {}) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically),
    ) {
        Text(title, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title, textAlign = TextAlign.Center)
        Text(advice, color = Theme.textSecondary, style = Theme.body, textAlign = TextAlign.Center)
        action()
    }
}

@Composable
fun Notice(text: String) {
    Text(text, Modifier.fillMaxWidth().padding(16.dp), Theme.warning, style = Theme.body)
}

@Composable
fun RetryButton(onClick: () -> Unit) {
    Button(onClick, shape = RectangleShape) { Text("Try again", style = Theme.title) }
}
