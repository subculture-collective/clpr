package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex

/** Marks the rows of a list that can change places. */
const val MOVABLE = "movable"

/** Moves the [MOVABLE] rows of a list under the finger. Each row's key is its id. */
class RowDragging(
    private val list: LazyListState, private val onMove: (id: String, to: String) -> Unit, private val onDrop: (String) -> Unit,
) {
    var dragged by mutableStateOf<String?>(null)
        private set

    /** How far the finger has taken the row from its place in the list. */
    var offset by mutableFloatStateOf(0f)
        private set

    /** The layout that the last move was based on. The list hasn't shown the move until it changes. */
    private var used: LazyListLayoutInfo? = null

    fun start(id: String) {
        dragged = id
        offset = 0f
    }

    fun drag(distance: Float) {
        offset += distance
        val layout = list.layoutInfo
        if (layout === used) return
        val row = layout.visibleItemsInfo.find { it.key == dragged } ?: return
        val middle = (row.offset + offset + row.size / 2).toInt()
        val other = layout.visibleItemsInfo.find {
            it.contentType == MOVABLE && it.key != row.key && middle in it.offset..it.offset + it.size
        } ?: return
        used = layout
        offset -= if (other.offset > row.offset) other.offset + other.size - row.size - row.offset else other.offset - row.offset
        // The list would otherwise follow its first row to the new place.
        if (minOf(row.index, other.index) == list.firstVisibleItemIndex) {
            list.requestScrollToItem(list.firstVisibleItemIndex, list.firstVisibleItemScrollOffset)
        }
        onMove(row.key as String, other.key as String)
    }

    fun stop() {
        val id = dragged ?: return
        dragged = null
        onDrop(id)
    }

    /** Scrolls while a row is held over an end of the list. */
    suspend fun scroll() {
        while (true) {
            withFrameNanos {}
            val layout = list.layoutInfo
            val row = layout.visibleItemsInfo.find { it.key == dragged } ?: continue
            val top = row.offset + offset
            val past = (top + row.size - layout.viewportEndOffset).coerceAtLeast(0f) + (top - layout.viewportStartOffset).coerceAtMost(0f)
            if (past != 0f) drag(list.scrollBy((past / 4).coerceIn(-24f, 24f)))
        }
    }
}

/** [onMove] puts one row in another's place on screen, and [onDrop] saves where a row ended up. */
@Composable
fun rememberRowDragging(list: LazyListState, onMove: (id: String, to: String) -> Unit, onDrop: (String) -> Unit): RowDragging {
    val move by rememberUpdatedState(onMove)
    val drop by rememberUpdatedState(onDrop)
    val dragging = remember(list) { RowDragging(list, { id, to -> move(id, to) }, { drop(it) }) }
    if (dragging.dragged != null) LaunchedEffect(dragging) { dragging.scroll() }
    return dragging
}

/** A row to drag by its handle or remove. Screen readers offer the moves by name: [onStep] takes -1 for up. */
@Composable
fun LazyItemScope.EditableRow(
    id: String, title: String, detail: String, dragging: RowDragging, onStep: (Int) -> Unit, onRemove: () -> Unit,
) {
    val isDragged = dragging.dragged == id
    val place = if (isDragged) Modifier.zIndex(1f).graphicsLayer { translationY = dragging.offset } else Modifier.animateItem()
    Row(
        place.fillMaxWidth().background(if (isDragged) Theme.surface else Theme.background).padding(horizontal = 4.dp, vertical = 8.dp),
        Arrangement.spacedBy(4.dp), Alignment.CenterVertically,
    ) {
        ActionButton("Remove $title", R.drawable.ic_clear, onClick = onRemove)
        Column(Modifier.weight(1f).semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
            Text(title, color = Theme.textPrimary, style = Theme.title)
            Text(detail, color = Theme.textSecondary, style = Theme.body)
        }
        Box(
            Modifier.size(48.dp)
                .pointerInput(dragging, id) {
                    detectVerticalDragGestures(
                        onDragStart = { dragging.start(id) }, onDragEnd = dragging::stop, onDragCancel = dragging::stop,
                    ) { change, distance ->
                        change.consume()
                        dragging.drag(distance)
                    }
                }
                .semantics {
                    contentDescription = "Move $title"
                    customActions = listOf(
                        CustomAccessibilityAction("Move up") { onStep(-1); true },
                        CustomAccessibilityAction("Move down") { onStep(1); true },
                    )
                },
            Alignment.Center,
        ) { Icon(painterResource(R.drawable.ic_move), null, Modifier.alpha(0.8f), Theme.textSecondary) }
    }
}

/** The list with the item at [from] moved to [to], or as it was if there is no such place. */
fun <T> List<T>.moved(from: Int, to: Int) =
    if (from in indices && to in indices) toMutableList().apply { add(to, removeAt(from)) } else this
