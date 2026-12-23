package tv.clpr.app

import java.text.NumberFormat
import java.time.format.FormatStyle
import androidx.annotation.Keep
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.material3.Text
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable

@Keep
enum class BrowseSection(val group: String, val title: String, val summary: String) {
    Countdowns("Watch", "Daily countdowns", "The clips that drew views fastest each day."),
    Playlists("Watch", "Playlists", "Sets of clips to watch in order."),
    Collections("Watch", "Collections", "Clips put together around creators, topics and moments."),
    Creators("Find", "Creators", "Who is trending, who is live and who just showed up."),
    Categories("Find", "Categories", "Clips by the game or category being streamed."),
    Tags("Find", "Tags", "What is trending, what is popular and every group of tags."),
    Topics("Find", "Topics", "Clips by what they're about, whatever the category."),
    Leaderboards("Rankings", "Leaderboards", "Who leads in uppies, engagement and creators."),
}

@Composable
fun BrowseScreen(onOpen: (BrowseSection) -> Unit) = Screen("Browse") { modifier ->
    Column(modifier.verticalScroll(rememberScrollState())) {
        BrowseSection.entries.groupBy { it.group }.forEach { (group, sections) ->
            ListHeading(group)
            sections.forEach { section ->
                LinkRow(section.title, section.summary) { onOpen(section) }
                HorizontalDivider(color = Theme.border)
            }
        }
    }
}

/** The list behind one entry of [BrowseScreen]. */
@Composable
fun SectionScreen(
    section: BrowseSection,
    api: ApiClient,
    onBack: () -> Unit,
    onOpen: (Any) -> Unit,
    onOpenCountdown: (CountdownEdition) -> Unit,
) = Screen(section.title, onBack) { modifier ->
    when (section) {
        BrowseSection.Countdowns -> PagedList(
            viewModel { PagedListModel({ "${it.editionDate}/${it.seriesSlug}" }, api::countdowns) },
            ListCopy("countdowns", "No countdowns yet", "Pull down to check again."), modifier,
            heading = CountdownEdition::day,
        ) { _, edition ->
            val first = edition.clips.firstOrNull()
            LinkRow(
                edition.title,
                first?.let { "#${it.position}: ${it.title} · ${it.broadcasterName}" }
                    ?: "Its clips are no longer available.",
                image = RowImage(first?.thumbnailUrl),
            ) { onOpenCountdown(edition) }
        }
        BrowseSection.Playlists -> PagedList(
            viewModel { PagedListModel({ it.playlist.id }) { page: Int? -> api.playlistListings(page ?: 1) } },
            ListCopy("playlists", "No playlists yet", "Pull down to check again."), modifier,
            heading = PlaylistListing::heading,
        ) { _, listing ->
            val playlist = listing.playlist
            LinkRow(
                playlist.title,
                listOfNotNull(count(playlist.clipCount, "clip"), playlist.description).joinToString(" · "),
                image = RowImage(playlist.image),
            ) { onOpen(playlist.route) }
        }
        BrowseSection.Collections -> CollectionsList(api, modifier, onOpen)
        BrowseSection.Creators -> PagedList(
            viewModel { PagedListModel({ "${it.heading}/${it.creator.broadcasterId}" }) { _: Int? -> Page(api.creators(), null) } },
            ListCopy("creators", "No creators to rank yet", "Pull down to check again."), modifier,
            heading = CreatorListing::heading,
        ) { _, listing ->
            val creator = listing.creator
            LinkRow(
                creator.broadcasterName,
                listing.liveDetail
                    ?: listOfNotNull(count(creator.totalClips, "clip"), creator.twitchCategoryName).joinToString(" · "),
                image = RowImage(creator.latestClipThumbnail),
            ) { onOpen(creator.collection) }
        }
        BrowseSection.Categories -> PagedList(
            viewModel { PagedListModel(Category::id) { page: Int? -> api.categories(page ?: 1) } },
            ListCopy("categories", "No categories yet", "Pull down to check again."), modifier,
        ) { _, category ->
            LinkRow(category.name, count(category.recentClipCount, "recent clip")) { onOpen(category.collection) }
        }
        BrowseSection.Tags -> TagDirectory(api, modifier, onOpen)
        BrowseSection.Leaderboards -> Leaderboards(api, modifier, onOpen)
        BrowseSection.Topics -> PagedList(
            viewModel { PagedListModel(Topic::id) { _: Int? -> Page(api.topics(), null) } },
            ListCopy("topics", "No topics yet", "Pull down to check again."), modifier,
        ) { _, topic -> LinkRow(topic.name, topic.description) { onOpen(topic.collection) } }
    }
}

/** One edition's screen. [title] is what to call it until its clips arrive. */
@Serializable
data class CountdownRoute(val day: String, val series: String, val title: String)

/** One place that a clip or a creator took in a daily countdown. */
@Serializable
class CountdownFeature(val editionDate: String, val seriesSlug: String, val seriesName: String, val position: Int) {
    val title get() = "#$position · $seriesName · ${countdownDay(editionDate, FormatStyle.MEDIUM)}"
    val route get() = CountdownRoute(editionDate, seriesSlug, seriesName)
}

/** [of] is a clip_id or a broadcaster_id. */
suspend fun ApiClient.countdownFeatures(of: Pair<String, String>): List<CountdownFeature> =
    get<Envelope<List<CountdownFeature>?>>("countdowns/featured", of).data.orEmpty()

/** Where a clip or a creator has placed in a daily countdown. Shows nothing until one has. */
@Composable
fun CountdownFeatures(features: List<CountdownFeature>, onOpen: (CountdownRoute) -> Unit) {
    if (features.isEmpty()) return
    Column {
        Text("Featured in countdown", Modifier.semantics { heading() }, Theme.textSecondary, style = Theme.title)
        features.take(3).forEach { feature ->
            Text(
                feature.title,
                Modifier.fillMaxWidth().clickable(role = Role.Button) { onOpen(feature.route) }
                    .heightIn(min = 48.dp).wrapContentHeight(),
                Theme.link, style = Theme.body,
            )
        }
        if (features.size > 3) Text("and ${features.size - 3} more", color = Theme.textSecondary, style = Theme.body)
    }
}

/** Counts down from the lowest rank to number 1. Ranks have gaps where a clip is gone. */
@Composable
fun CountdownScreen(
    route: CountdownRoute, api: ApiClient, onBack: () -> Unit, onOpen: (id: String) -> Unit,
    onPlay: (PlaybackRoute) -> Unit,
) = Screen(route.title, onBack) { modifier ->
    val model = viewModel {
        PagedListModel({ it: Pair<CountdownEdition, CountdownClip> -> it.second.clipId }) { _: Int? ->
            val edition = api.countdown(route.day, route.series)
            Page(edition.clips.sortedByDescending(CountdownClip::position).map { edition to it }, null)
        }
    }
    PagedList(
        model,
        ListCopy("clips", "No clips left", "The clips in this countdown are no longer available."), modifier,
        heading = { (edition, _) ->
            if (edition.clips.size == edition.size) edition.day
            else "${edition.day} · ${edition.clips.size} of ${edition.size} still available"
        },
        header = if (model.items.isNullOrEmpty()) null else ({
            PrimaryButton("Play countdown", Modifier.padding(16.dp)) {
                onPlay(PlaybackRoute(route.title, null, 0, "${route.day}/${route.series}"))
            }
        }),
    ) { _, (_, clip) ->
        LinkRow(clip.title, clip.broadcasterName, clip.position, RowImage(clip.thumbnailUrl)) { onOpen(clip.clipId) }
    }
}

fun count(number: Number, noun: String) =
    "${NumberFormat.getInstance().format(number)} $noun${if (number.toLong() == 1L) "" else "s"}"
