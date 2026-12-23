package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.launch

private class Choices(
    val creators: List<Creator>,
    val topics: List<Topic>,
    val tags: List<ClipTag>,
    val chosen: Interests?,
)

/** The featured topics, and any other that is already [chosen], so it can be taken back. */
private suspend fun ApiClient.topicsToChoose(chosen: List<String>): List<Topic> {
    val featured = featuredTopics()
    val others = chosen - featured.map { it.slug }.toSet()
    if (others.isEmpty()) return featured
    return featured + get<TopicResponse>("categories").categories.orEmpty().filter { it.slug in others }
}

/** The most used of the [popular] tags, and any other that is already [chosen], by its ID. */
fun tagsToChoose(popular: List<ClipTag>, chosen: List<String>): List<ClipTag> {
    val offered = popular.filter { it.isChip && it.id != null }.uniqueByLabel().take(24)
    val others = chosen - offered.mapNotNull { it.id }.toSet()
    return offered + popular.filter { it.id in others }
}

/** The API takes this many of each. */
private const val MOST = 10

@Composable
fun InterestsDialog(session: Session) {
    val close = { session.offersInterests = false }
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Screen("Set up your feed", close) { InterestsChooser(session.api, isFirstTime = true, it, onDone = close) }
    }
}

/**
 * What someone wants to see more of. After a first sign-in it also offers creators to
 * follow, and can be skipped. [onDone] runs once it is saved or skipped.
 */
@Composable
fun InterestsChooser(api: ApiClient, isFirstTime: Boolean, modifier: Modifier = Modifier, onDone: () -> Unit) {
    val session = LocalSession.current
    val model = viewModel(key = "interests $isFirstTime ${session.account?.id} ${session.generation}") {
        LoadedModel {
            val chosen = if (isFirstTime) null else api.interests()
            Choices(
                if (isFirstTime) api.creators().map { it.creator }.distinctBy { it.broadcasterId }.take(18) else emptyList(),
                api.topicsToChoose(chosen?.preferredTopics.orEmpty()),
                tagsToChoose(api.popularTags(), chosen?.preferredTags.orEmpty()),
                chosen,
            )
        }
    }
    Column(modifier) {
        Loaded(model, "choices", Modifier.weight(1f)) { choices -> Form(api, choices, isFirstTime, onDone) }
        if (isFirstTime) {
            TextButton(onDone, Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Text("Skip for now", color = Theme.link, style = Theme.body)
            }
        }
    }
}

@Composable
private fun Form(api: ApiClient, choices: Choices, isFirstTime: Boolean, onDone: () -> Unit) {
    val scope = rememberCoroutineScope()
    var creators by remember { mutableStateOf(emptySet<String>()) }
    var topics by remember { mutableStateOf(choices.chosen?.preferredTopics.orEmpty().toSet()) }
    var tags by remember { mutableStateOf(choices.chosen?.preferredTags.orEmpty().toSet()) }
    var problem by remember { mutableStateOf<String?>(null) }
    var isSaving by remember { mutableStateOf(false) }
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        Arrangement.spacedBy(12.dp),
    ) {
        Text("All choices are optional.", color = Theme.textSecondary, style = Theme.body)
        if (isFirstTime) {
            Group("Who do you watch?", choices.creators.map { it.broadcasterId to it.broadcasterName }, creators) {
                creators = it
            }
        }
        Group("Topics", choices.topics.map { it.slug to it.name }, topics) { topics = it }
        Group("Tags", choices.tags.map { it.id.orEmpty() to it.label }, tags) { tags = it }
        problem?.let {
            Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, Theme.warning, style = Theme.body)
        }
        val canSave = if (isFirstTime) creators.size + topics.size + tags.size > 0 else true
        PrimaryButton("Save", enabled = canSave, isWorking = isSaving) {
            isSaving = true
            problem = null
            scope.launch {
                try {
                    if (isFirstTime) api.finishOnboarding(creators, topics, tags) else api.saveInterests(topics, tags)
                    onDone()
                } catch (error: ApiError) {
                    problem = "That didn't save. ${error.advice}"
                }
                isSaving = false
            }
        }
    }
}

@Composable
private fun Group(
    title: String,
    options: List<Pair<String, String>>,
    chosen: Set<String>,
    onChange: (Set<String>) -> Unit,
) {
    if (options.isEmpty()) return
    Text(title, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        options.forEach { (id, name) ->
            val selected = id in chosen
            FilterChip(
                selected, { onChange(if (selected) chosen - id else chosen + id) },
                { Text(if (selected) "✓ $name" else name, style = Theme.body) },
                enabled = selected || chosen.size < MOST,
            )
        }
    }
}
