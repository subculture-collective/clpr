package tv.clpr.app

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.NumberFormat
import java.time.ZoneOffset
import java.util.Locale
import kotlin.math.abs
import kotlin.time.Instant
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

@Serializable
data class CreatorOverview(
    val totalClips: Int,
    val totalViews: Long,
    val totalUpvotes: Long,
    val totalComments: Long,
    /** A fraction: votes and comments for each view. */
    val avgEngagementRate: Double,
    val followerCount: Long,
)

/** What analytics counted for one of a creator's best clips. The clip itself comes in the same object. */
@Serializable
data class ClipFigures(val views: Long, val engagementRate: Double)

class RankedClip(val clip: Clip, val figures: ClipFigures) {
    val detail
        get() = listOf(
            counted(figures.views, "view"), counted(clip.voteScore.toLong(), "vote"),
            counted((clip.commentCount ?: 0).toLong(), "comment"), "${percent(figures.engagementRate)} engagement",
        ).joinToString(" · ")
}

/** "1 view" or "1,234 views", without Android's formatter, so unit tests can read it. */
fun counted(number: Long, noun: String) =
    "${NumberFormat.getInstance().format(number)} $noun${if (abs(number) == 1L) "" else "s"}"

/** A fraction as "4.25%". */
fun percent(fraction: Double, digits: Int = 2): String = String.format(Locale.getDefault(), "%.${digits}f%%", fraction * 100)

/** How many views or votes a day brought. */
@Serializable
data class TrendPoint(val date: Instant, val value: Long) {
    val day get() = monthAndDay(date, ZoneOffset.UTC)
}

/** What a chart of these says, in words. */
val List<TrendPoint>.summary: String
    get() {
        val best = maxByOrNull { it.value } ?: return ""
        val numbers = NumberFormat.getInstance()
        return "${numbers.format(sumOf { it.value })} in total. Most on ${best.day}: ${numbers.format(best.value)}."
    }

@Serializable
data class Audience(
    val topCountries: List<Country>? = null,
    val deviceTypes: List<Device>? = null,
    val totalViews: Long,
) {
    /** [percentage] is of 100. */
    @Serializable
    data class Country(val country: String, val viewCount: Long, val percentage: Double) {
        val name: String
            get() = if (country == "XX") "Unknown" else Locale.Builder().setRegion(country).build().getDisplayCountry(Locale.US)
                .ifEmpty { country }
    }

    @Serializable
    data class Device(val deviceType: String, val viewCount: Long, val percentage: Double) {
        val name get() = deviceType.replaceFirstChar(Char::uppercase)
    }
}

class CreatorReport(
    val overview: CreatorOverview?,
    val clips: List<RankedClip>,
    val views: List<TrendPoint>,
    val votes: List<TrendPoint>,
    val audience: Audience,
)

enum class ClipRanking(val value: String) {
    Views("views"), Votes("votes"), Comments("comments");

    val title get() = "By $value"
}

enum class TrendRange(val days: Int, val title: String) {
    Week(7, "7 days"), Month(30, "30 days"), Quarter(90, "90 days"), Year(365, "1 year")
}

@Serializable
private class RankedClips(val clips: List<JsonObject>? = null)

@Serializable
private class Trend(val data: List<TrendPoint>? = null)

suspend fun ApiClient.creatorReport(name: String, ranking: ClipRanking, days: Int): CreatorReport = coroutineScope {
    val path = "creators/$name/analytics"
    fun trend(metric: String) = async { get<Trend>("$path/trends", "metric" to metric, "days" to "$days").data.orEmpty() }
    val overview = async {
        try {
            get<CreatorOverview>("$path/overview")
        } catch (error: ApiError) {
            if (error.isMissing) null else throw error
        }
    }
    val clips = async { get<RankedClips>("$path/clips", "sort" to ranking.value, "limit" to "10").clips.orEmpty() }
    val views = trend("clip_views")
    val votes = trend("votes")
    val audience = async { get<Audience>("$path/audience", "limit" to "10") }
    CreatorReport(
        overview.await(),
        clips.await().map {
            RankedClip(
                json.decodeFromJsonElement(Clip.serializer(), it),
                json.decodeFromJsonElement(ClipFigures.serializer(), it),
            )
        },
        views.await(), votes.await(), audience.await(),
    )
}

/** The order and period that someone chose. */
class ReportChoices : ViewModel() {
    var ranking by mutableStateOf(ClipRanking.Views)
    var range by mutableStateOf(TrendRange.Month)
}

@Composable
fun AnalyticsScreen(name: String, nav: Navigator) = Screen("Analytics", nav::back) { modifier ->
    val choices = viewModel { ReportChoices() }
    val model = viewModel { LoadedModel { nav.api.creatorReport(name, choices.ranking, choices.range.days) } }
    Loaded(model, "analytics", modifier) { report ->
        if (report.overview == null && report.clips.isEmpty()) {
            Message("No analytics for $name yet", "Analytics appear once clpr has tracked clips from this creator.")
            return@Loaded
        }
        LazyColumn(Modifier.fillMaxSize()) {
            model.error?.let { item { Notice("Couldn't refresh. ${it.advice}") } }
            item {
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                    Text(name, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                    Note("Performance metrics and insights for clips")
                    val overview = report.overview
                    if (overview != null) {
                        Figures(overview)
                    } else {
                        Note(
                            "Summary not available yet. clpr hasn't built an overview for $name, so the clips and " +
                                "trends below cover what has been tracked so far.",
                        )
                    }
                }
            }
            item { FormHeading("Top clips", Modifier.padding(horizontal = 16.dp)) }
            item {
                SegmentPicker(ClipRanking.entries, choices.ranking, ClipRanking::title) {
                    choices.ranking = it
                    model.reload()
                }
            }
            if (report.clips.isEmpty()) item { Note("No clips tracked yet.", Modifier.padding(horizontal = 16.dp)) }
            items(report.clips, key = { it.clip.id }) { ranked ->
                LinkRow(ranked.clip.title, ranked.detail, image = ranked.clip.picture) { nav.openClip(ranked.clip) }
                HorizontalDivider(color = Theme.border)
            }
            item { FormHeading("Trends", Modifier.padding(horizontal = 16.dp)) }
            item {
                SegmentPicker(TrendRange.entries, choices.range, TrendRange::title) {
                    choices.range = it
                    model.reload()
                }
            }
            item {
                Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
                    TrendChart("Views over time", report.views, "No view history recorded for this period yet.")
                    TrendChart("Votes over time", report.votes, "No votes recorded for this period yet.")
                }
            }
            item { AudienceFigures(report.audience) }
        }
    }
}

@Composable
private fun Figures(overview: CreatorOverview) {
    val numbers = NumberFormat.getInstance()
    val figures = listOf(
        Triple("Total clips", numbers.format(overview.totalClips), "Clips on clpr"),
        Triple("Total views", numbers.format(overview.totalViews), "Across all clips"),
        Triple("Total upvotes", numbers.format(overview.totalUpvotes), "Community approval"),
        Triple("Total comments", numbers.format(overview.totalComments), "Conversation"),
        Triple("Average engagement", percent(overview.avgEngagementRate), "Votes and comments for each view"),
        Triple("Followers", numbers.format(overview.followerCount), "Community size"),
    )
    // Large text needs the whole width.
    val columns = if (LocalDensity.current.fontScale < 1.5f) 2 else 1
    figures.chunked(columns).forEach { row ->
        Row(Modifier.height(IntrinsicSize.Min), Arrangement.spacedBy(12.dp)) {
            row.forEach { (title, value, explanation) ->
                Column(
                    Modifier.weight(1f).fillMaxHeight().background(Theme.surface).padding(12.dp)
                        .semantics(mergeDescendants = true) {},
                    Arrangement.spacedBy(4.dp),
                ) {
                    Note(title)
                    Text(value, color = Theme.textPrimary, style = Theme.rank)
                    Note(explanation)
                }
            }
        }
    }
}

/** A bar for each day, and the same in words underneath. */
@Composable
private fun TrendChart(title: String, points: List<TrendPoint>, empty: String) {
    FormHeading(title)
    if (points.isEmpty()) {
        Note(empty)
        return
    }
    val highest = points.maxOf { it.value }.coerceAtLeast(1)
    val first = points.minOf { it.date }
    val slots = ((points.maxOf { it.date } - first).inWholeDays + 1).toInt()
    Canvas(Modifier.fillMaxWidth().height(160.dp).semantics { contentDescription = "Chart: $title" }) {
        val slot = size.width / slots
        points.forEach {
            val height = size.height * it.value.coerceAtLeast(0) / highest
            drawRect(
                Theme.action, Offset((it.date - first).inWholeDays * slot, size.height - height),
                Size((slot * 0.8f).coerceAtLeast(1f), height),
            )
        }
        drawRect(Theme.border, Offset(0f, size.height - 1.dp.toPx()), Size(size.width, 1.dp.toPx()))
    }
    Note(points.summary)
}

@Composable
private fun AudienceFigures(audience: Audience) {
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(8.dp)) {
        FormHeading("Audience")
        if (audience.totalViews == 0L) {
            Note("No audience data yet. It appears after clips gather some views.")
            return@Column
        }
        Note("Based on ${NumberFormat.getInstance().format(audience.totalViews)} views from the last 90 days")
        Shares("Devices", audience.deviceTypes.orEmpty().map { Triple(it.name, it.viewCount, it.percentage) })
        Shares("Top countries", audience.topCountries.orEmpty().map { Triple(it.name, it.viewCount, it.percentage) })
    }
}

/** Named parts of the views, each with a bar for its share. */
@Composable
private fun Shares(title: String, parts: List<Triple<String, Long, Double>>) {
    FormHeading(title)
    parts.forEach { (name, views, percentage) ->
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                "$name · ${percent(percentage / 100, 1)} · ${counted(views, "view")}", color = Theme.textPrimary,
                style = Theme.body,
            )
            Box(Modifier.fillMaxWidth().height(8.dp).background(Theme.surface)) {
                Box(Modifier.fillMaxWidth((percentage / 100).toFloat().coerceIn(0f, 1f)).fillMaxHeight().background(Theme.action))
            }
        }
    }
}
