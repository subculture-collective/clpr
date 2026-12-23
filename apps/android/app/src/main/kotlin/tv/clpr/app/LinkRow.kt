package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage

/** The picture beside a [LinkRow]. A null [url] keeps its space. */
class RowImage(val url: String?)

/** A row that opens a screen: text, and optionally a rank, a small picture and a [menu] for holding it. */
@Composable
fun LinkRow(
    title: String,
    detail: String?,
    rank: Int? = null,
    image: RowImage? = null,
    menu: (@Composable (close: () -> Unit) -> Unit)? = null,
    /** Draws how much was watched on the picture, as a percentage. */
    watched: Double? = null,
    /** What tapping does, where that's worth saying. */
    prompt: String? = null,
    /** A person's picture. Null for rows about something else. */
    portrait: RowImage? = null,
    /** A few more words under the detail, on two lines at most. */
    note: String? = null,
    onClick: () -> Unit,
) = MenuRow(listOfNotNull(rank?.let { "Number $it" }, title, detail, note, prompt).joinToString(", "), menu, onClick) {
    Row(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
        if (rank != null) {
            Text("$rank", Modifier.widthIn(min = 32.dp), if (rank == 1) Theme.link else Theme.textTertiary, style = Theme.rank)
        }
        // Large text needs the whole width.
        if (image != null && LocalDensity.current.fontScale < 1.5f) {
            Box(Modifier.size(112.dp, 63.dp).background(Theme.surface)) {
                AsyncImage(image.url, contentDescription = null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                if (watched != null) WatchedBar(watched, Modifier.align(Alignment.BottomCenter))
            }
        }
        if (portrait != null && LocalDensity.current.fontScale < 1.5f) Avatar(portrait.url, title)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, color = Theme.textPrimary, style = Theme.title)
            if (detail != null) Text(detail, color = Theme.textSecondary, style = Theme.body)
            if (note != null) {
                Text(note, color = Theme.textSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis, style = Theme.body)
            }
            if (prompt != null) Text(prompt, color = Theme.link, style = Theme.body)
        }
    }
}
