package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SheetValue
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope

/** The clips a [FeedChoice] asks for, starting over whenever the choice changes. */
class FeedModel(
    private val api: ApiClient,
    initial: FeedChoice,
    private val save: (FeedChoice) -> Unit = {},
) : ViewModel() {
    var choice by mutableStateOf(initial)
        private set
    /** Null until the list for [choice] is on screen. */
    var clips by mutableStateOf<PagedListModel<Clip, String>?>(null)
        private set

    fun choose(next: FeedChoice) {
        if (next == choice) return
        choice = next
        save(next)
        forget()
    }

    fun load() {
        val choice = choice
        clips = PagedListModel(Clip::id) { cursor: String? ->
            if (choice.scope == FeedChoice.Scope.Following) api.followingFeed(cursor?.toInt() ?: 1)
            else api.feed(choice, cursor)
        }
    }

    private fun forget() {
        clips?.viewModelScope?.cancel()
        clips = null
    }

    override fun onCleared() = forget()
}

/** The first tab: every clip, or the ones from the account's follows. */
@Composable
fun FeedScreen(model: FeedModel, onOpen: (Clip) -> Unit, onOpenScreen: (route: Any) -> Unit) = Screen(
    "Clips", actions = { SubmitButton { onOpenScreen(SubmitRoute()) } },
) { modifier ->
    val session = LocalSession.current
    var isFiltering by rememberSaveable { mutableStateOf(false) }
    val choice = model.choice
    val isFollowing = choice.scope == FeedChoice.Scope.Following
    Column(modifier) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(16.dp, 8.dp)) {
            FeedChoice.Scope.entries.forEach { scope ->
                SegmentedButton(scope == choice.scope, { model.choose(choice.copy(scope = scope)) }, RectangleShape, icon = {}) {
                    Text(scope.label, style = Theme.body)
                }
            }
        }
        if (!isFollowing) {
            SortBar(choice, model::choose) {
                val count = choice.filterNames.size
                TextButton({ isFiltering = true }, Modifier.heightIn(min = 48.dp)) {
                    Text(if (count == 0) "Filters" else "Filters ($count)", color = Theme.link, style = Theme.title)
                }
            }
            if (choice.filterNames.isNotEmpty()) {
                ActiveFilters(choice.filterNames, { model.choose(choice.without(it)) }) {
                    model.choose(choice.withoutFilters())
                }
            }
        }
        if (isFollowing && !session.isSignedIn) {
            Message("Clips from creators you follow", "Sign in to follow creators and see their new clips here.") {
                PrimaryButton("Sign in") {
                    session.perform("see clips from creators you follow", "Couldn't load your follows.") {}
                }
            }
        } else {
            ClipPages(model, onOpen) {
                if (isFollowing) {
                    TextButton({ onOpenScreen(FindCreatorsRoute) }, Modifier.heightIn(min = 48.dp)) {
                        Text("Find creators", color = Theme.link, style = Theme.title)
                    }
                }
            }
        }
    }
    if (isFiltering) {
        val options = viewModel(key = "filters") { LoadedModel { session.api.filterOptions() } }
        FeedFilterSheet(options, choice, model::choose) { isFiltering = false }
    }
}

/** The list for the model's choice. [emptyAction] offers somewhere to go when there is nothing. */
@Composable
fun ClipPages(
    model: FeedModel,
    onOpen: (Clip) -> Unit,
    modifier: Modifier = Modifier,
    empty: ListCopy? = null,
    emptyAction: @Composable () -> Unit = {},
) {
    val choice = model.choice
    val clips = model.clips
    if (clips == null) {
        LaunchedEffect(choice) { model.load() }
        return
    }
    val isAll = choice.scope == FeedChoice.Scope.All
    val note: (@Composable () -> Unit)? = if (isAll && choice.sort == FeedChoice.Sort.Trending) {
        {
            Text(
                "Ranked by new views, votes and comments (estimated).",
                Modifier.fillMaxWidth().padding(16.dp, 8.dp), Theme.textTertiary, style = Theme.data,
            )
        }
    } else {
        null
    }
    key(clips) {
        ClipList(
            clips, empty ?: choice.emptyCopy, modifier, onOpen,
            showsRanks = isAll && choice.sort != FeedChoice.Sort.New, header = note, emptyAction = emptyAction,
        )
    }
}

private val FeedChoice.emptyCopy: ListCopy
    get() {
        if (scope == FeedChoice.Scope.Following) {
            return ListCopy(
                "clips", "Nothing from your follows yet",
                "Follow creators from their pages, and their new clips show up here.",
            )
        }
        if (filterNames.isNotEmpty()) return ListCopy("clips", "No clips match", "Change or clear the filters.")
        val title = if (sort == FeedChoice.Sort.Trending) "Nothing is trending yet" else "No clips yet"
        val advice = if (usesTimeframe && timeframe != FeedChoice.Timeframe.All) {
            "Try a longer time, or pull down to check again."
        } else {
            "Pull down to check again."
        }
        return ListCopy("clips", title, advice)
    }

/** The sort menu, and whatever else belongs beside it. */
@Composable
fun SortBar(choice: FeedChoice, onChoose: (FeedChoice) -> Unit, trailing: @Composable () -> Unit = {}) {
    FlowRow(Modifier.fillMaxWidth().padding(horizontal = 4.dp), Arrangement.SpaceBetween) {
        SortMenu(
            choice.sortSummary,
            listOfNotNull(
                FeedChoice.Sort.entries.map { MenuChoice(it.label, it == choice.sort) { onChoose(choice.copy(sort = it)) } },
                FeedChoice.Timeframe.entries.map {
                    MenuChoice(choice.label(it), it == choice.timeframe) { onChoose(choice.copy(timeframe = it)) }
                }.takeIf { choice.usesTimeframe },
            ),
        )
        trailing()
    }
}

class MenuChoice(val label: String, val isChosen: Boolean, val onChoose: () -> Unit)

/**
 * A button naming what is chosen, which opens a menu to change it. Each group is one choice.
 * [name] says what is being chosen.
 */
@Composable
fun SortMenu(summary: String, groups: List<List<MenuChoice>>, name: String = "Sort") {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        TextButton(
            { isOpen = true },
            Modifier.heightIn(min = 48.dp).semantics { contentDescription = "$name: $summary" },
        ) {
            Text(summary, Modifier.clearAndSetSemantics {}, Theme.link, style = Theme.title)
            Icon(painterResource(R.drawable.ic_menu_open), contentDescription = null, tint = Theme.link)
        }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) {
            groups.forEachIndexed { index, group ->
                if (index > 0) HorizontalDivider(color = Theme.border)
                group.forEach { choice ->
                    DropdownMenuItem(
                        { Text(choice.label, style = Theme.body) },
                        { isOpen = false; choice.onChoose() },
                        Modifier.semantics { selected = choice.isChosen },
                        trailingIcon = if (choice.isChosen) {
                            { Icon(painterResource(R.drawable.ic_check), contentDescription = null, tint = Theme.link) }
                        } else {
                            null
                        },
                    )
                }
            }
        }
    }
}

/** The filters that are on. Tapping one takes it off. */
@Composable
fun ActiveFilters(names: List<String>, onRemove: (String) -> Unit, onClear: () -> Unit) {
    Row(
        Modifier.horizontalScroll(rememberScrollState()).padding(16.dp, 0.dp, 16.dp, 8.dp),
        Arrangement.spacedBy(8.dp),
        Alignment.CenterVertically,
    ) {
        names.forEach { name ->
            Row(
                Modifier.background(Theme.surface)
                    .clickable(role = Role.Button) { onRemove(name) }
                    .heightIn(min = 48.dp).padding(horizontal = 12.dp)
                    .clearAndSetSemantics { contentDescription = "Remove filter: $name" },
                Arrangement.spacedBy(6.dp),
                Alignment.CenterVertically,
            ) {
                Text(name, color = Theme.textPrimary, style = Theme.body)
                Icon(painterResource(R.drawable.ic_clear), contentDescription = null, tint = Theme.textSecondary)
            }
        }
        TextButton(onClear, Modifier.heightIn(min = 48.dp)) {
            Text("Clear all", color = Theme.link, style = Theme.title)
        }
    }
}

/** What can be chosen in the filters. */
class FilterOptions(
    val categories: List<FeedChoice.Named>,
    val tags: List<FeedChoice.Named>,
    val languages: List<FeedChoice.Named>,
)

suspend fun ApiClient.filterOptions(): FilterOptions = coroutineScope {
    val games = async { categories(1).items }
    val tags = popularTags()
    FilterOptions(
        games.await().map { FeedChoice.Named(it.twitchGameId, it.name) },
        tags.filter { it.isChip }.uniqueByLabel().map { FeedChoice.Named(it.slug, it.label) },
        tags.filter { it.lane == "language" }.map { FeedChoice.Named(it.slug, it.label) },
    )
}

@Composable
private fun FeedFilterSheet(
    options: LoadedModel<FilterOptions>,
    choice: FeedChoice,
    onChoose: (FeedChoice) -> Unit,
    onDismiss: () -> Unit,
) {
    FilterSheet(options, choice.filterNames.isNotEmpty(), { onChoose(choice.withoutFilters()) }, onDismiss) { found ->
        FilterRow("Category", "Any category", choice.category, found.categories) { onChoose(choice.copy(category = it)) }
        FilterRow("Tag", "Any tag", choice.tag, found.tags) { onChoose(choice.copy(tag = it)) }
        FilterRow("Length", "Any length", choice.length, FeedChoice.lengths) { onChoose(choice.copy(length = it)) }
        FilterRow("Language", "Any language", choice.language, found.languages) { onChoose(choice.copy(language = it)) }
        FlowRow(
            Modifier.fillMaxWidth()
                .toggleable(choice.hidesMature, role = Role.Switch) { onChoose(choice.copy(hidesMature = it)) }
                .heightIn(min = 56.dp).padding(16.dp, 8.dp).wrapContentHeight(),
            Arrangement.SpaceBetween,
            itemVerticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Hide mature clips", color = Theme.textPrimary, style = Theme.body)
            Switch(choice.hidesMature, onCheckedChange = null)
        }
    }
}

/** A sheet of filters under "Clear all" and "Done". */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FilterSheet(
    options: LoadedModel<FilterOptions>,
    canClear: Boolean,
    onClear: () -> Unit,
    onDismiss: () -> Unit,
    rows: @Composable (FilterOptions) -> Unit,
) {
    ModalBottomSheet(
        onDismiss,
        sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded)),
        shape = RectangleShape,
        containerColor = Theme.background,
    ) {
        FlowRow(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp),
            Arrangement.SpaceBetween,
            itemVerticalAlignment = Alignment.CenterVertically,
        ) {
            TextButton(onClear, Modifier.heightIn(min = 48.dp), canClear) {
                Text("Clear all", color = if (canClear) Theme.link else Theme.textTertiary, style = Theme.title)
            }
            Text("Filters", Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
            TextButton(onDismiss, Modifier.heightIn(min = 48.dp)) {
                Text("Done", color = Theme.link, style = Theme.title)
            }
        }
        Loaded(options, "filters") { found ->
            Column(Modifier.verticalScroll(rememberScrollState())) { rows(found) }
        }
    }
}

@Composable
fun FilterRow(
    title: String,
    any: String,
    chosen: FeedChoice.Named?,
    options: List<FeedChoice.Named>,
    onChoose: (FeedChoice.Named?) -> Unit,
) {
    var isOpen by remember { mutableStateOf(false) }
    // The saved one stays choosable when it is no longer among the popular ones.
    val all = if (chosen == null || chosen in options) options else listOf(chosen) + options
    Box {
        Column(
            Modifier.fillMaxWidth().clickable(role = Role.DropdownList) { isOpen = true }
                .heightIn(min = 56.dp).padding(16.dp, 8.dp)
                .clearAndSetSemantics { contentDescription = "$title, ${chosen?.name ?: any}" },
        ) {
            Text(title, color = Theme.textTertiary, style = Theme.data)
            Text(chosen?.name ?: any, color = Theme.link, style = Theme.body)
        }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) {
            (listOf(null) + all).forEach { option ->
                DropdownMenuItem(
                    { Text(option?.name ?: any, style = Theme.body) },
                    { isOpen = false; onChoose(option) },
                    Modifier.semantics { selected = option == chosen },
                )
            }
        }
    }
    HorizontalDivider(color = Theme.border)
}
