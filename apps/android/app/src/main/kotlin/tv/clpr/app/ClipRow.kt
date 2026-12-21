package tv.clpr.app

import android.icu.text.CompactDecimalFormat
import android.text.format.DateUtils
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import java.util.Locale
import kotlin.math.roundToInt

@Composable
fun ClipRow(clip: Clip, rank: Int?, onClick: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(bottom = 16.dp)
            .clearAndSetSemantics { contentDescription = clip.spokenLabel(rank) },
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        ClipThumbnail(clip)
        Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
            if (rank != null) Text("$rank", color = if (rank == 1) Theme.link else Theme.textTertiary, style = Theme.rank)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(clip.title, color = Theme.textPrimary, style = Theme.title)
                clip.excerpt?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
                Text(listOfNotNull(clip.broadcasterName, clip.gameName).joinToString(" · "), color = Theme.textSecondary, style = Theme.body)
                Text("${clip.viewsText} · ${clip.ageText}", color = Theme.textTertiary, style = Theme.data)
            }
        }
    }
}

@Composable
fun ClipThumbnail(clip: Clip, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().aspectRatio(16f / 9).background(Theme.surface), Alignment.Center) {
        if (clip.isNsfw) {
            Text("Mature content", color = Theme.textSecondary, style = Theme.body)
        } else {
            AsyncImage(clip.thumbnailUrl, contentDescription = null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        }
        clip.duration?.let {
            Text(
                it.roundToInt().let { seconds -> "%d:%02d".format(seconds / 60, seconds % 60) },
                Modifier.align(Alignment.BottomEnd).padding(8.dp).background(Color.Black.copy(alpha = 0.8f))
                    .padding(horizontal = 6.dp, vertical = 2.dp),
                Theme.textPrimary,
                style = Theme.data,
            )
        }
    }
}

val Clip.viewsText: String
    get() {
        if (viewCount == 1) return "1 view"
        val format = CompactDecimalFormat.getInstance(Locale.getDefault(), CompactDecimalFormat.CompactStyle.SHORT)
        return "${format.format(viewCount)} views"
    }

val Clip.ageText: String
    get() = DateUtils.getRelativeTimeSpanString(createdAt.toEpochMilliseconds()).toString()

private fun Clip.spokenLabel(rank: Int?) = listOfNotNull(
    rank?.let { "Number $it" },
    title,
    broadcasterName,
    gameName,
    "Mature content".takeIf { isNsfw },
    duration?.let { "${it.roundToInt()} seconds" },
    viewsText,
    excerpt?.let { "Transcript: $it" },
).joinToString(", ")
