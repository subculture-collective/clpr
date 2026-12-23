package tv.clpr.app

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.NumberFormat
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.time.Instant
import kotlin.time.toJavaInstant
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable

@Serializable
class AnalyticsOverview(
    val totalUsers: Int,
    val activeUsersDaily: Int?,
    val activeUsersMonthly: Int?,
    val totalClips: Int,
    val clipsAddedToday: Int,
    val totalVotes: Int,
    val totalComments: Int,
    /** Minutes. */
    val avgSessionDuration: Double?,
)

/** The API sends null for an empty list. */
@Serializable
class AnalyticsContent(
    val mostPopularGames: List<Category>?,
    val mostPopularCreators: List<Creator>?,
    val trendingTags: List<Tag>?,
) {
    @Serializable
    class Category(val gameName: String, val clipCount: Int)

    @Serializable
    class Creator(val creatorName: String, val viewCount: Int)

    @Serializable
    class Tag(val tagName: String, val usageCount: Int)
}

@Serializable
class TrendPoint(val date: Instant, val value: Int)

@Serializable
private class Trend(val data: List<TrendPoint>?)

class AnalyticsSummary(val overview: AnalyticsOverview, val content: AnalyticsContent)

class AnalyticsTrends(val users: List<TrendPoint>, val clips: List<TrendPoint>)

suspend fun ApiClient.analyticsSummary(): AnalyticsSummary = coroutineScope {
    val overview = async { get<AnalyticsOverview>("admin/analytics/overview") }
    val content = async { get<AnalyticsContent>("admin/analytics/content") }
    AnalyticsSummary(overview.await(), content.await())
}

suspend fun ApiClient.analyticsTrends(days: Int): AnalyticsTrends = coroutineScope {
    suspend fun trend(metric: String) =
        get<Trend>("admin/analytics/trends", "metric" to metric, "days" to "$days").data.orEmpty()
    val users = async { trend("users") }
    val clips = async { trend("clips") }
    AnalyticsTrends(users.await(), clips.await())
}

@Composable
fun AnalyticsScreen(api: ApiClient, onBack: () -> Unit) = Screen("Platform analytics", onBack) { modifier ->
    var days by rememberSaveable { mutableIntStateOf(30) }
    val summary = viewModel(key = "analytics") { LoadedModel { api.analyticsSummary() } }
    val trends = viewModel(key = "trends $days") { LoadedModel { api.analyticsTrends(days) } }
    Loaded(summary, "analytics", modifier) { found ->
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 16.dp)) {
            Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
                Overview(found.overview)
                FormHeading("Growth trends")
            }
            SegmentPicker(listOf(7, 30, 90, 365), days, { if (it == 365) "1 year" else "$it days" }) { days = it }
            Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
                val loaded = trends.value
                val error = trends.error
                when {
                    loaded != null -> {
                        TrendSection("New users over time", loaded.users)
                        TrendSection("New clips over time", loaded.clips)
                    }
                    error != null -> {
                        Text("Couldn't load the trends. ${error.advice}", color = Theme.warning, style = Theme.body)
                        RetryButton { trends.reload() }
                    }
                    else -> Loading("Loading trends")
                }
                Ranking(
                    "Most popular Twitch categories",
                    found.content.mostPopularGames.orEmpty().map { it.gameName to it.clipCount }, "clip",
                )
                Ranking(
                    "Most popular creators",
                    found.content.mostPopularCreators.orEmpty().map { it.creatorName to it.viewCount }, "view",
                )
                Ranking(
                    "Trending tags (last 7 days)",
                    found.content.trendingTags.orEmpty().map { it.tagName to it.usageCount }, "use",
                )
            }
        }
    }
}

@Composable
private fun Overview(found: AnalyticsOverview) {
    FactRow("Total users", found.totalUsers.formatted)
    FactRow("Daily active users", found.activeUsersDaily?.formatted ?: "Unavailable")
    FactRow("Monthly active users", found.activeUsersMonthly?.formatted ?: "Unavailable")
    FactRow("Total clips", found.totalClips.formatted)
    FactRow("Clips added today", found.clipsAddedToday.formatted)
    FactRow("Total votes", found.totalVotes.formatted)
    FactRow("Total comments", found.totalComments.formatted)
    FactRow(
        "Average session",
        found.avgSessionDuration?.let { "${oneDecimal(it)} min" } ?: "Unavailable",
    )
}

fun oneDecimal(number: Double): String = NumberFormat.getInstance().run {
    minimumFractionDigits = 1
    maximumFractionDigits = 1
    format(number)
}

/** Trends count days in UTC. */
private fun day(date: Instant) =
    DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withZone(ZoneOffset.UTC).format(date.toJavaInstant())

/** The words under the title say what the chart shows, for anyone who can't see it. */
@Composable
private fun TrendSection(title: String, points: List<TrendPoint>) {
    FormHeading(title)
    if (points.isEmpty()) {
        Text("Nothing in this range.", color = Theme.textSecondary, style = Theme.body)
        return
    }
    val most = points.maxBy { it.value }
    val last = points.last()
    Text(
        "${points.sumOf { it.value }.formatted} in this range. Most on ${day(most.date)}: ${most.value.formatted}. " +
            "Latest, ${day(last.date)}: ${last.value.formatted}.",
        color = Theme.textSecondary, style = Theme.body,
    )
    val color = Theme.link
    Canvas(Modifier.fillMaxWidth().height(180.dp)) {
        val dot = 3.dp.toPx()
        val step = if (points.size > 1) (size.width - 2 * dot) / (points.size - 1) else 0f
        val places = points.mapIndexed { index, point ->
            val share = point.value.toFloat() / most.value.coerceAtLeast(1)
            Offset(dot + index * step, size.height - dot - share * (size.height - 2 * dot))
        }
        val line = Path().apply {
            places.forEachIndexed { index, at -> if (index == 0) moveTo(at.x, at.y) else lineTo(at.x, at.y) }
        }
        drawPath(line, color, style = Stroke(2.dp.toPx()))
        // A year of dots would run together.
        if (points.size <= 31) places.forEach { drawCircle(color, dot, it) }
    }
    Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
        Text(day(points.first().date), color = Theme.textTertiary, style = Theme.data)
        Text(day(last.date), color = Theme.textTertiary, style = Theme.data)
    }
}

@Composable
private fun Ranking(title: String, entries: List<Pair<String, Int>>, noun: String) {
    FormHeading(title)
    if (entries.isEmpty()) Text("Nothing yet.", color = Theme.textSecondary, style = Theme.body)
    val most = entries.maxOfOrNull { it.second }?.coerceAtLeast(1) ?: 1
    for ((name, number) in entries) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            FactRow(name, count(number, noun))
            Box(Modifier.fillMaxWidth(number.toFloat() / most).height(4.dp).background(Theme.link))
        }
    }
}
