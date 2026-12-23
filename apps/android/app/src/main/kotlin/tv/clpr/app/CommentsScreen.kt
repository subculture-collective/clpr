package tv.clpr.app

import android.content.Context
import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlin.time.Clock
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

@Serializable
data class CommentsRoute(val clipId: String)

@Serializable
data object BlockedRoute

/** The screens for conversation and safety. */
fun NavGraphBuilder.commentScreens(nav: Navigator) {
    composable<CommentsRoute> { entry ->
        val clipId = entry.toRoute<CommentsRoute>().clipId
        val account = LocalSession.current.account?.id
        val drafts = LocalContext.current.getSharedPreferences("drafts", Context.MODE_PRIVATE)
        val model = viewModel { CommentsModel(clipId, nav.api, account, SavedDrafts(drafts)) }
        CommentsScreen(clipId, model, nav::back) {
            nav.open(UserRoute(it))
        }
    }
    composable<BlockedRoute> { BlockedScreen(nav::back) { nav.open(UserRoute(it)) } }
}

/** The list of threads, or one thread opened from it. */
@Composable
fun CommentsScreen(clipId: String, model: CommentsModel, onBack: () -> Unit, onUser: (String) -> Unit) {
    val session = LocalSession.current
    val root = model.threads.lastOrNull()
    val focus = remember { FocusRequester() }
    val listState = rememberLazyListState()
    var deleting by remember { mutableStateOf<Comment?>(null) }
    var blocking by remember { mutableStateOf<Comment?>(null) }
    val closeThread = { model.threads = model.threads.dropLast(1) }
    BackHandler(root != null, closeThread)
    LaunchedEffect(session.account?.id) { model.signedInAs(session.account?.id) }
    // A list stays on the comment it was showing, which would hide a new one above it.
    LaunchedEffect(model.postedOnTop) { if (model.postedOnTop > 0) listState.scrollToItem(0) }

    Screen(
        if (root == null) "Comments" else "Thread",
        if (root == null) onBack else closeThread,
        actions = { if (root == null) SortMenu(model) },
    ) { modifier ->
        val actions = CommentActions(
            clipId = clipId,
            model = model,
            open = onUser,
            reply = { model.write(Draft.Reply(it)); focus.requestFocus() },
            edit = { model.write(Draft.Edit(it)); focus.requestFocus() },
            delete = { deleting = it },
            block = { comment -> session.perform("block someone", "Couldn't block them.") { blocking = comment } },
        )
        Column(modifier.fillMaxSize().background(Theme.background).imePadding()) {
            Box(Modifier.weight(1f)) {
                if (root == null) {
                    PagedList(
                        model.list, ListCopy("comments", "No comments yet", "Be the first to say something."),
                        state = listState,
                    ) { _, comment ->
                        Column(Modifier.padding(vertical = 8.dp)) {
                            commentLines(comment, model.collapsed).forEach { Line(it, actions) }
                        }
                    }
                } else {
                    val comment = model.list.items.orEmpty().find(root)
                    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(vertical = 8.dp)) {
                        if (comment != null) items(commentLines(comment, model.collapsed)) { Line(it, actions) }
                    }
                }
            }
            Composer(model, focus)
        }
    }

    deleting?.let { comment ->
        val isOwn = comment.userId == session.account?.id
        val verb = if (isOwn) "Delete" else "Remove"
        ConfirmDialog(
            "$verb this comment?",
            if (isOwn) "This can't be undone." else "Everyone sees that a moderator removed it. This can't be undone.",
            verb, { deleting = null },
        ) {
            session.perform("delete your comment", "Couldn't ${verb.lowercase()} the comment.") {
                model.delete(comment, isOwn)
            }
        }
    }
    blocking?.let { comment ->
        val name = comment.authorDisplayName
        ConfirmDialog(
            "Block $name?", "Their comments are hidden from you, and you stop following each other.", "Block",
            { blocking = null },
        ) {
            session.perform("block someone", "Couldn't block $name.") {
                session.api.block(comment.userId)
                model.blocked += comment.userId
                session.show("Blocked $name. You can unblock them from the You tab.")
            }
        }
    }
    model.reporting?.let { ReportDialog(ReportTarget(ReportTarget.Kind.Comment, it)) { model.reporting = null } }
}

@Composable
private fun SortMenu(model: CommentsModel) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        TextButton(
            { isOpen = true },
            Modifier.heightIn(min = 48.dp).semantics { contentDescription = "Sort, ${model.sort.title}" },
        ) { Text(model.sort.title, color = Theme.link, style = Theme.title) }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) {
            CommentSort.entries.forEach { sort ->
                DropdownMenuItem(
                    text = { Text(sort.title, style = Theme.body) },
                    onClick = { isOpen = false; model.show(sort) },
                    modifier = Modifier.semantics { selected = sort == model.sort },
                )
            }
        }
    }
}

/** What a comment's buttons do. */
private class CommentActions(
    val clipId: String,
    val model: CommentsModel,
    val reply: (Comment) -> Unit,
    val edit: (Comment) -> Unit,
    val delete: (Comment) -> Unit,
    val block: (Comment) -> Unit,
    val open: (String) -> Unit,
)

@Composable
private fun Line(line: CommentLine, actions: CommentActions) {
    val model = actions.model
    val session = LocalSession.current
    val comment = line.comment
    val total = comment.children.size + comment.missingReplies
    fun load() = model.viewModelScope.launch {
        try {
            model.loadReplies(comment)
        } catch (error: ApiError) {
            session.show(error, "Couldn't load the replies.")
        }
    }
    Indented(line.depth) {
        when (line) {
            is CommentLine.Shown -> Cell(comment, actions)
            is CommentLine.More -> if (comment.id in model.loadingReplies) {
                Loading("Loading replies", Modifier.size(32.dp))
            } else {
                val label = "Show ${comment.missingReplies} more ${replies(comment.missingReplies)}"
                LinkText(label, "$label to ${comment.spoken()}") { load() }
            }
            is CommentLine.Thread -> "View $total ${replies(total)}".let { label ->
                LinkText(label, "$label to ${comment.spoken()}") { model.threads += comment.id }
            }
            is CommentLine.Collapsed -> "Show $total ${replies(total)}".let { label ->
                LinkText(label, "$label to ${comment.spoken()}") { model.collapsed -= comment.id }
            }
        }
    }
}

private fun replies(count: Int) = if (count == 1) "reply" else "replies"

/** Who wrote it and how it starts, to tell one comment's buttons from another's when read out. */
private fun Comment.spoken() =
    "$authorDisplayName: ${markdownBlocks(content).firstOrNull()?.text?.text.orEmpty().take(40)}"

/** A line beside each reply shows what it answers. */
@Composable
private fun Indented(depth: Int, content: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().height(IntrinsicSize.Min)
            .padding(start = 16.dp + 12.dp * maxOf(depth - 1, 0), end = 16.dp),
    ) {
        if (depth > 0) {
            Box(Modifier.width(2.dp).fillMaxHeight().background(Theme.border))
            Spacer(Modifier.width(10.dp))
        }
        Box(Modifier.weight(1f)) { content() }
    }
}

@Composable
private fun LinkText(title: String, label: String = title, onClick: () -> Unit) {
    TextButton(
        onClick, Modifier.heightIn(min = 48.dp).semantics { contentDescription = label }, shape = RectangleShape,
    ) {
        Text(title, color = Theme.link, style = Theme.title)
    }
}

@Composable
private fun Cell(comment: Comment, actions: CommentActions) {
    val model = actions.model
    val name = comment.authorDisplayName
    when {
        comment.userId in model.blocked -> Placeholder("You blocked $name.")
        comment.isHiddenByCreatorModeration == true ->
            Placeholder(comment.creatorModerationMessage ?: "This comment is hidden.")
        comment.isRemoved ->
            Placeholder(if (comment.isDeletedByAuthor) "Deleted by its author" else "Removed by a moderator")
        else -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Header(comment) { actions.open(comment.authorUsername) }
            CommentText(comment.content)
            Buttons(comment, actions)
        }
    }
}

@Composable
private fun Placeholder(text: String) {
    Text(
        text, Modifier.padding(vertical = 12.dp), Theme.textTertiary, style = Theme.body, fontStyle = FontStyle.Italic,
    )
}

/** Opens the author's profile. It wraps onto more lines when large text needs it. */
@Composable
private fun Header(comment: Comment, onOpen: () -> Unit) {
    val role = comment.authorRole?.takeIf { it == "moderator" || it == "admin" }?.replaceFirstChar(Char::uppercase)
    val age = DateUtils.getRelativeTimeSpanString(
        comment.createdAt.toEpochMilliseconds(), System.currentTimeMillis(), DateUtils.MINUTE_IN_MILLIS,
        DateUtils.FORMAT_ABBREV_RELATIVE,
    ).toString()
    val karma = comment.authorKarma?.let { "${it.formatted} uppies" }
    val details = listOfNotNull(role, karma, age, "edited".takeIf { comment.isEdited }).joinToString(" · ")
    FlowRow(
        Modifier.fillMaxWidth().clickable(onClickLabel = "Open profile", role = Role.Button, onClick = onOpen)
            .heightIn(min = 48.dp).wrapContentHeight()
            // Told apart from the same person's other comments.
            .semantics { contentDescription = "${comment.spoken()}, $details" },
        Arrangement.spacedBy(8.dp), Arrangement.spacedBy(4.dp), itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(comment.authorAvatarUrl, comment.authorDisplayName, 24.dp)
        Text(comment.authorDisplayName, color = Theme.textPrimary, style = Theme.title)
        Text(details, color = Theme.textTertiary, style = Theme.data)
    }
}

@Composable
private fun Buttons(comment: Comment, actions: CommentActions) {
    val model = actions.model
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        VoteButton(comment, 1, model)
        Text(
            "${comment.voteScore}",
            Modifier.semantics { contentDescription = "Score ${comment.voteScore}" },
            Theme.textSecondary, style = Theme.data,
        )
        VoteButton(comment, -1, model)
        if ((model.list.items.orEmpty().depth(comment.id) ?: 0) < MAX_COMMENT_DEPTH) {
            LinkText("Reply", "Reply to ${comment.spoken()}") { actions.reply(comment) }
        }
        Spacer(Modifier.weight(1f))
        Menu(comment, actions)
    }
}

@Composable
private fun VoteButton(comment: Comment, value: Int, model: CommentsModel) {
    val session = LocalSession.current
    val isOn = comment.userVote == value
    IconButton(
        { session.perform("vote on comments", "Couldn't save your vote.") { model.vote(comment.id, if (isOn) 0 else value) } },
        Modifier.semantics { selected = isOn },
    ) {
        Icon(
            painterResource(if (isOn) R.drawable.ic_vote_filled else R.drawable.ic_vote),
            "${if (value > 0) "Upvote" else "Downvote"}, ${comment.spoken()}",
            if (value > 0) Modifier else Modifier.rotate(180f),
            if (isOn) Theme.link else Theme.textTertiary,
        )
    }
}

@Composable
private fun Menu(comment: Comment, actions: CommentActions) {
    val model = actions.model
    val session = LocalSession.current
    val context = LocalContext.current
    val account = session.account
    val isOwn = comment.userId == account?.id
    var isOpen by remember { mutableStateOf(false) }

    @Composable
    fun Item(title: String, onClick: () -> Unit) {
        DropdownMenuItem(text = { Text(title, style = Theme.body) }, onClick = { isOpen = false; onClick() })
    }

    Box {
        IconButton({ isOpen = true }) {
            Icon(
                painterResource(R.drawable.ic_more), "More for ${comment.spoken()}",
                tint = Theme.textTertiary,
            )
        }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) {
            if (isOwn && (Clock.System.now() - comment.createdAt).inWholeSeconds < EDIT_WINDOW_SECONDS) {
                Item("Edit") { actions.edit(comment) }
            }
            if (isOwn || account?.canModerate == true) Item(if (isOwn) "Delete" else "Remove") { actions.delete(comment) }
            Item("Share") { context.share(Website.comment(comment.id, actions.clipId)) }
            if (comment.children.isNotEmpty()) {
                Item(if (comment.id in model.collapsed) "Show replies" else "Hide replies") {
                    model.collapsed =
                        if (comment.id in model.collapsed) model.collapsed - comment.id else model.collapsed + comment.id
                }
            }
            if (!isOwn) {
                Item("Report") {
                    session.perform("report a comment", "Couldn't open the report.") { model.reporting = comment.id }
                }
                Item("Block ${comment.authorDisplayName}") { actions.block(comment) }
            }
        }
    }
}

@Composable
private fun Composer(model: CommentsModel, focus: FocusRequester) {
    val session = LocalSession.current
    val focusManager = LocalFocusManager.current
    val draft = model.draft
    val isEditing = draft is Draft.Edit
    val length = model.text.text.length
    var isFocused by remember { mutableStateOf(false) }

    fun submit() {
        val failure = if (isEditing) "Couldn't save your changes." else "Couldn't post your comment."
        session.perform("comment", failure) {
            model.isPosting = true
            try {
                model.submit()
                focusManager.clearFocus()
            } catch (error: ApiError.Server) {
                // The server says why, like a suspension or the end of the edit window.
                val why = error.message
                if (why == null || (error.status != 400 && error.status != 403)) throw error
                session.show("$failure ${why.replaceFirstChar(Char::uppercase)}.", isProblem = true)
            } finally {
                model.isPosting = false
            }
        }
    }

    Column(Modifier.background(Theme.background)) {
        HorizontalDivider(color = Theme.border)
        val title = when (draft) {
            Draft.New -> null
            is Draft.Reply -> "Replying to ${draft.comment.authorDisplayName}"
            is Draft.Edit -> "Editing your comment"
        }
        if (title != null) {
            Row(Modifier.padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f), Theme.textSecondary, style = Theme.data)
                LinkText("Cancel") {
                    model.write(Draft.New)
                    focusManager.clearFocus()
                }
            }
        }
        if (isFocused || model.text.text.isNotEmpty()) Formatting(model, focus)
        Row(
            Modifier.padding(start = 16.dp, top = 8.dp, end = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            OutlinedTextField(
                model.text,
                { if (it.text.length <= MAX_COMMENT_LENGTH) model.type(it) },
                Modifier.weight(1f).focusRequester(focus).onFocusChanged { isFocused = it.isFocused },
                textStyle = Theme.body,
                placeholder = { Text("Add a comment", style = Theme.body) },
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                maxLines = 5,
                shape = RectangleShape,
            )
            val canSend = model.text.text.isNotBlank() && !model.isPosting
            IconButton(::submit, Modifier.size(56.dp), enabled = canSend) {
                if (model.isPosting) {
                    CircularProgressIndicator(
                        Modifier.size(24.dp).semantics { contentDescription = "Working" }, color = Theme.textSecondary,
                    )
                } else {
                    Icon(
                        painterResource(R.drawable.ic_send), if (isEditing) "Save" else "Post comment",
                        tint = if (canSend) Theme.action else Theme.textTertiary,
                    )
                }
            }
        }
        if (length > MAX_COMMENT_LENGTH - 500) {
            Text(
                "${MAX_COMMENT_LENGTH - length} characters left", Modifier.padding(start = 16.dp, bottom = 8.dp),
                Theme.textTertiary, style = Theme.data,
            )
        }
    }
}

@Composable
private fun Formatting(model: CommentsModel, focus: FocusRequester) {
    var isPreviewing by rememberSaveable { mutableStateOf(false) }
    Column(Modifier.padding(horizontal = 8.dp)) {
        FlowRow(Modifier.fillMaxWidth()) {
            MarkdownFormat.entries.forEach { format ->
                LinkText(format.name) {
                    val next = format.apply(model.text)
                    if (next.text.length <= MAX_COMMENT_LENGTH) model.type(next)
                    focus.requestFocus()
                }
            }
            LinkText(if (isPreviewing) "Hide preview" else "Preview") { isPreviewing = !isPreviewing }
        }
        if (isPreviewing) {
            Column(
                Modifier.padding(horizontal = 8.dp).fillMaxWidth().border(1.dp, Theme.border).heightIn(max = 160.dp)
                    .verticalScroll(rememberScrollState()).padding(8.dp).semantics { contentDescription = "Preview" },
            ) { CommentText(model.text.text.ifBlank { "Nothing to preview." }) }
        }
    }
}
