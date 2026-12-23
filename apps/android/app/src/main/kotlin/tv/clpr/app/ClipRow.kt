package tv.clpr.app

import android.icu.text.CompactDecimalFormat
import android.icu.text.MeasureFormat
import android.icu.util.Measure
import android.icu.util.MeasureUnit
import android.text.format.DateUtils
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import java.util.Locale
import kotlin.math.roundToInt

@Composable
fun ClipRow(clip: Clip, rank: Int?, onClick: () -> Unit) {
    MenuRow(clip.spokenLabel(rank), { ClipMenu(clip, it) }, onClick) {
        Column(Modifier.padding(bottom = 16.dp), Arrangement.spacedBy(12.dp)) { Contents(clip, rank) }
    }
}

@Composable
private fun Contents(clip: Clip, rank: Int?) {
    ClipThumbnail(clip)
    Row(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
        if (rank != null) Text("$rank", color = if (rank == 1) Theme.link else Theme.textTertiary, style = Theme.rank)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(clip.title, color = Theme.textPrimary, style = Theme.title)
            clip.excerpt?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
            Text(listOfNotNull(clip.broadcasterName, clip.gameName).joinToString(" · "), color = Theme.textSecondary, style = Theme.body)
            Text(clip.statsText, color = Theme.textTertiary, style = Theme.data)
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
        clip.lengthText?.let {
            Text(
                it,
                Modifier.align(Alignment.BottomEnd).padding(8.dp).background(Color.Black.copy(alpha = 0.8f))
                    .padding(horizontal = 6.dp, vertical = 2.dp),
                Theme.textPrimary,
                style = Theme.data,
            )
        }
    }
}

/** How much of a clip was watched, along the foot of its picture. The words with it say the same. */
@Composable
fun WatchedBar(percent: Double, modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().height(4.dp).background(Color.Black.copy(alpha = 0.6f))) {
        Box(Modifier.fillMaxWidth((percent / 100).toFloat().coerceIn(0f, 1f)).fillMaxHeight().background(Theme.action))
    }
}

/** "1.2K" */
fun compact(number: Int): String =
    CompactDecimalFormat.getInstance(Locale.getDefault(), CompactDecimalFormat.CompactStyle.SHORT).format(number)

/** "1 view" or "1.2K views". */
private fun counted(number: Int, noun: String) = "${compact(number)} $noun${if (number == 1) "" else "s"}"

/** "0:32" */
val Clip.lengthText get() = length?.roundToInt()?.let { "%d:%02d".format(it / 60, it % 60) }

/** Channel and length, for a small row. */
val Clip.byline get() = listOfNotNull(broadcasterName, lengthText).joinToString(" · ")

/** The picture for a small row; mature clips have none. */
val Clip.picture get() = RowImage(thumbnailUrl.takeUnless { isNsfw })

val Clip.pointsText get() = counted(voteScore, "point")

/** Views, points and comments. Points and comments are left out while there are none. */
private val Clip.counts
    get() = listOfNotNull(
        counted(viewCount, "view"), pointsText.takeIf { voteScore != 0 },
        commentCount?.takeIf { it > 0 }?.let { counted(it, "comment") },
    )

val Clip.statsText get() = (counts + ageText).joinToString(" · ")

val Clip.ageText: String
    get() = DateUtils.getRelativeTimeSpanString(createdAt.toEpochMilliseconds()).toString()

/** "1 minute, 30 seconds" */
private fun spokenLength(seconds: Int): String {
    val parts = listOf(Measure(seconds / 60, MeasureUnit.MINUTE), Measure(seconds % 60, MeasureUnit.SECOND))
        .filter { it.number != 0 }
    return MeasureFormat.getInstance(Locale.getDefault(), MeasureFormat.FormatWidth.WIDE).formatMeasures(*parts.toTypedArray())
}

private fun Clip.spokenLabel(rank: Int?) = listOfNotNull(
    rank?.let { "Number $it" },
    title,
    broadcasterName,
    gameName,
    "Mature content".takeIf { isNsfw },
    length?.let { spokenLength(it.roundToInt()) },
    *counts.toTypedArray(),
    excerpt?.let { "Transcript: $it" },
).joinToString(", ")
