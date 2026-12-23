package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

private const val MOST_TOPICS = 5

@Serializable
private class TopicsOfClip(val topics: List<Chosen>?) {
    @Serializable
    class Chosen(val topicId: String)
}

/** Every topic, including the narrower ones that browsing leaves out. */
suspend fun ApiClient.allTopics(): List<Topic> =
    get<TopicResponse>("categories", "type" to "topic").categories.orEmpty()

/** "Speed runs!" gives "speed-runs". */
fun topicSlug(name: String) =
    name.lowercase().split(Regex("[^a-z0-9]+")).filter { it.isNotEmpty() }.joinToString("-")

@Composable
fun TopicsAdminScreen(nav: Navigator) {
    val api = nav.api
    var isChoosingClip by rememberSaveable { mutableStateOf(false) }
    var correcting by remember { mutableStateOf<Clip?>(null) }
    Screen("Topics", nav::back) { modifier ->
        val model = viewModel { PagedListModel(Topic::id) { _: Int? -> Page(api.allTopics(), null) } }
        ReloadAfterDecisions(model::reload)
        PagedList(
            model, ListCopy("topics", "No topics", "There is nothing to merge or split."), modifier,
            header = {
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                    Text(
                        "Correct clip topics and safely merge or split topics.",
                        color = Theme.textSecondary, style = Theme.body,
                    )
                    PrimaryButton("Correct a clip's topics") { isChoosingClip = true }
                }
            },
        ) { _, topic ->
            LinkRow(topic.name, topic.description?.takeIf { it.isNotEmpty() }) {
                nav.open(TopicAdminRoute(topic.id, topic.name, topic.slug))
            }
        }
    }
    if (isChoosingClip) ClipPicker("Choose clip", api, { isChoosingClip = false }) { correcting = it }
    correcting?.let { ClipTopicsForm(it) { correcting = null } }
}

/** Which topics one clip belongs to. */
@Composable
private fun ClipTopicsForm(clip: Clip, onDismiss: () -> Unit) {
    val session = LocalSession.current
    val api = session.api
    var topics by remember { mutableStateOf<List<Topic>?>(null) }
    var chosen by remember { mutableStateOf(setOf<String>()) }
    var problem by remember { mutableStateOf<ApiError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(clip.id, attempt) {
        problem = null
        try {
            val all = api.allTopics()
            chosen = api.get<TopicsOfClip>("clips/${clip.id}/topics").topics.orEmpty().map { it.topicId }.toSet()
            topics = all
        } catch (error: ApiError) {
            problem = error
        }
    }
    FormDialog(
        "Clip topics", "Save", "Couldn't save the topics.",
        isComplete = topics != null && chosen.size <= MOST_TOPICS, onDismiss,
        onSave = {
            val ids = topics.orEmpty().map { it.id }.filter { it in chosen }
            api.text(
                Method.PUT, "admin/clips/${clip.id}/topics",
                buildJsonObject { putJsonArray("topic_ids") { ids.forEach { add(it) } } },
            )
            session.show("Topics saved.")
        },
        explain = { it.complaint },
    ) {
        Text(clip.title, color = Theme.textPrimary, style = Theme.title)
        val error = problem
        when {
            error != null -> {
                Text("Couldn't load the topics. ${error.advice}", color = Theme.warning, style = Theme.body)
                RetryButton { attempt++ }
            }
            topics == null -> Loading("Loading topics")
        }
        topics?.forEach { topic ->
            val isOn = topic.id in chosen
            SwitchRow(topic.name, null, isOn, enabled = isOn || chosen.size < MOST_TOPICS) {
                chosen = if (it) chosen + topic.id else chosen - topic.id
            }
        }
        if (topics != null) Text("Up to $MOST_TOPICS topics.", color = Theme.textSecondary, style = Theme.body)
    }
}

/** A topic's clips, to split some off, and the way to merge it into another. */
@Composable
fun TopicAdminScreen(route: TopicAdminRoute, nav: Navigator) {
    val api = nav.api
    val session = LocalSession.current
    var chosen by rememberSaveable { mutableStateOf(listOf<String>()) }
    var isSplitting by rememberSaveable { mutableStateOf(false) }
    var others by remember { mutableStateOf(emptyList<Topic>()) }
    var confirmation by remember { mutableStateOf<Confirmation?>(null) }
    LaunchedEffect(Unit) {
        try {
            others = api.allTopics().filter { it.id != route.id }
        } catch (_: ApiError) {
            // Without them there is nothing to merge into.
        }
    }
    Screen(route.name, nav::back, actions = {
        OverflowMenu("Merge into") { close ->
            others.forEach { target ->
                MenuItem(target.name) {
                    close()
                    val leave = nav.closer()
                    confirmation = Confirmation(
                        "Merge ${route.name} into ${target.name}?",
                        "Its clips move to ${target.name} and ${route.name} goes away. You can't undo this.",
                        "Merge", "Couldn't merge the topics.",
                    ) {
                        api.text(
                            Method.POST, "admin/topics/${route.id}/merge",
                            buildJsonObject { put("target_topic_id", target.id) },
                        )
                        leave()
                        session.show("Merged into ${target.name}.")
                    }
                }
            }
        }
    }) { modifier ->
        val model = viewModel {
            val topic = ClipCollection(ClipCollection.Kind.Topic, route.slug, route.name)
            PagedListModel(Clip::id) { page: Int? -> api.clips(topic, page ?: 1) }
        }
        ReloadAfterDecisions(model::reload)
        // A clip may leave the topic while it is chosen.
        LaunchedEffect(model.items) {
            val shown = model.items?.map { it.id } ?: return@LaunchedEffect
            chosen = chosen.filter { it in shown }
        }
        Column(modifier.background(Theme.background)) {
            PagedList(
                model,
                ListCopy("clips", "No clips here", "${route.name} has no public clips to split off."),
                Modifier.weight(1f),
                header = {
                    Text(
                        "Choose clips to split off into a new topic, or merge all of ${route.name} into another one.",
                        Modifier.padding(16.dp), Theme.textSecondary, style = Theme.body,
                    )
                },
            ) { _, clip ->
                val isChosen = clip.id in chosen
                Row(
                    Modifier.fillMaxWidth()
                        .toggleable(isChosen, role = Role.Checkbox) { chosen = if (it) chosen + clip.id else chosen - clip.id }
                        .heightIn(min = 48.dp).padding(16.dp),
                    Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
                        Text(clip.title, color = Theme.textPrimary, style = Theme.title)
                        Text(clip.byline, color = Theme.textSecondary, style = Theme.body)
                    }
                    Checkbox(isChosen, onCheckedChange = null)
                }
            }
            PrimaryButton(
                if (chosen.isEmpty()) "Choose clips to split off" else "Split off ${count(chosen.size, "clip")}",
                Modifier.padding(16.dp), enabled = chosen.isNotEmpty(),
            ) { isSplitting = true }
        }
    }
    if (isSplitting) SplitForm(route, chosen, { isSplitting = false }) { chosen = emptyList() }
    Confirm(confirmation) { confirmation = null }
}

@Composable
private fun SplitForm(route: TopicAdminRoute, clips: List<String>, onDismiss: () -> Unit, onDone: () -> Unit) {
    val session = LocalSession.current
    var name by rememberSaveable { mutableStateOf("") }
    var slug by rememberSaveable { mutableStateOf("") }
    var description by rememberSaveable { mutableStateOf("") }
    FormDialog(
        "New topic", "Split", "Couldn't split the topic.",
        isComplete = name.isNotBlank() && topicSlug(slug).isNotEmpty(), onDismiss,
        onSave = {
            session.api.text(
                Method.POST, "admin/topics/${route.id}/split",
                buildJsonObject {
                    put("name", name.trim())
                    put("slug", topicSlug(slug))
                    put("description", description.trim())
                    putJsonArray("clip_ids") { clips.forEach { add(it) } }
                },
            )
            session.show("Split into ${name.trim()}.")
            session.moderationVersion++
            onDone()
        },
        explain = { it.complaint },
    ) {
        FormField("Name", name, { name = it; slug = topicSlug(it) }, limit = 100)
        FormField("Slug", slug, { slug = it }, limit = 100)
        FormField("Description (optional)", description, { description = it }, limit = 500, isLong = true)
        Text(
            "${count(clips.size, "clip")} will move from ${route.name} to the new topic.",
            color = Theme.textSecondary, style = Theme.body,
        )
    }
}
