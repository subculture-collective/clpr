package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage

/** The picture beside a [LinkRow]. A null [url] keeps its space. */
class RowImage(val url: String?)

/** A row that opens a screen: text, and optionally a rank and a small picture. */
@Composable
fun LinkRow(title: String, detail: String?, rank: Int? = null, image: RowImage? = null, onClick: () -> Unit) {
    val label = listOfNotNull(rank?.let { "Number $it" }, title, detail).joinToString(", ")
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(16.dp)
            .clearAndSetSemantics { contentDescription = label },
        Arrangement.spacedBy(12.dp),
    ) {
        if (rank != null) {
            Text("$rank", Modifier.widthIn(min = 32.dp), if (rank == 1) Theme.link else Theme.textTertiary, style = Theme.rank)
        }
        // Large text needs the whole width.
        if (image != null && LocalDensity.current.fontScale < 1.5f) {
            AsyncImage(
                image.url, contentDescription = null,
                Modifier.size(112.dp, 63.dp).background(Theme.surface), contentScale = ContentScale.Crop,
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(title, color = Theme.textPrimary, style = Theme.title)
            if (detail != null) Text(detail, color = Theme.textSecondary, style = Theme.body)
        }
    }
}
