package tv.clpr.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlin.time.Instant
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** The server takes edits for this many seconds. */
const val EDIT_WINDOW_SECONDS = 15 * 60

/** The longest comment the website accepts. */
const val MAX_COMMENT_LENGTH = 5000

/** The server refuses replies below this many levels, counting from zero. */
const val MAX_COMMENT_DEPTH = 9

/** Deeper replies would leave too little room for their text. */
const val INDENT_LIMIT = 3

@Serializable
data class Comment(
    val id: String,
    val userId: String,
    val content: String,
    val voteScore: Int,
    val isEdited: Boolean,
    val isRemoved: Boolean,
    val createdAt: Instant,
    val authorUsername: String,
    val authorDisplayName: String,
    val authorAvatarUrl: String? = null,
    val authorKarma: Int? = null,
    val authorRole: String? = null,
    val userVote: Int? = null,
    val replyCount: Int? = null,
    val replies: List<Comment>? = null,
    val isHiddenByCreatorModeration: Boolean? = null,
    val creatorModerationMessage: String? = null,
) {
    val children get() = replies.orEmpty()
    val missingReplies get() = maxOf((replyCount ?: 0) - children.size, 0)
    val isDeletedByAuthor get() = isRemoved && content == "[deleted]"

    fun withVote(vote: Int) = copy(voteScore = voteScore + vote - (userVote ?: 0), userVote = vote.takeIf { it != 0 })

    fun withReplies(found: List<Comment>): Comment {
        val known = children.map { it.id }.toSet()
        return copy(replies = children + found.filter { it.id !in known })
    }
}

enum class CommentSort(val title: String) {
    Best("Best"), Top("Top"), New("New"), Old("Old"), Controversial("Controversial")
}

/** One line of a thread as it is drawn. */
sealed class CommentLine {
    abstract val comment: Comment
    abstract val depth: Int

    data class Shown(override val comment: Comment, override val depth: Int) : CommentLine()

    /** Replies that the list didn't bring. */
    data class More(override val comment: Comment, override val depth: Int) : CommentLine()

    /** Replies too deep to indent further, which open on their own screen. */
    data class Thread(override val comment: Comment, override val depth: Int) : CommentLine()
    data class Collapsed(override val comment: Comment, override val depth: Int) : CommentLine()
}

fun commentLines(comment: Comment, collapsed: Set<String>, depth: Int = 0): List<CommentLine> {
    val shown = listOf(CommentLine.Shown(comment, depth))
    return when {
        comment.children.isEmpty() && comment.missingReplies == 0 -> shown
        comment.id in collapsed -> shown + CommentLine.Collapsed(comment, depth + 1)
        depth >= INDENT_LIMIT -> shown + CommentLine.Thread(comment, depth)
        else -> shown + comment.children.flatMap { commentLines(it, collapsed, depth + 1) } +
            listOfNotNull(CommentLine.More(comment, depth + 1).takeIf { comment.missingReplies > 0 })
    }
}

fun List<Comment>.find(id: String): Comment? =
    firstNotNullOfOrNull { if (it.id == id) it else it.children.find(id) }

/** How far below the top level a comment sits. */
fun List<Comment>.depth(id: String): Int? =
    firstNotNullOfOrNull { comment -> if (comment.id == id) 0 else comment.children.depth(id)?.let { it + 1 } }

fun List<Comment>.change(id: String, edit: (Comment) -> Comment): List<Comment> = map {
    if (it.id == id) edit(it) else it.copy(replies = it.replies?.change(id, edit))
}

@Serializable
private class CommentPage(val comments: List<Comment>?, val nextCursor: Int, val hasMore: Boolean)

@Serializable
private class Replies(val replies: List<Comment>?)

suspend fun ApiClient.comments(clipId: String, sort: CommentSort, offset: Int): Page<Comment, Int> {
    val found = get<CommentPage>(
        "clips/$clipId/comments",
        "sort" to sort.name.lowercase(), "cursor" to "$offset", "limit" to "20", "include_replies" to "true",
    )
    return Page(found.comments.orEmpty(), if (found.hasMore) found.nextCursor else null)
}

suspend fun ApiClient.replies(commentId: String, offset: Int): List<Comment> =
    get<Replies>("comments/$commentId/replies", "cursor" to "$offset", "limit" to "50").replies.orEmpty()

suspend fun ApiClient.postComment(clipId: String, content: String, parentId: String?): Comment =
    send(
        Method.POST, "clips/$clipId/comments",
        buildJsonObject {
            put("content", content)
            if (parentId != null) put("parent_comment_id", parentId)
        },
    )

suspend fun ApiClient.editComment(id: String, content: String) {
    send<JsonObject>(Method.PUT, "comments/$id", buildJsonObject { put("content", content) })
}

suspend fun ApiClient.deleteComment(id: String) {
    text(Method.DELETE, "comments/$id")
}

/** 1, -1, or 0 to take the vote back. */
suspend fun ApiClient.voteOnComment(id: String, vote: Int) {
    text(Method.POST, "comments/$id/vote", buildJsonObject { put("vote", vote) })
}

/** What the text box is writing. */
sealed class Draft {
    data object New : Draft()
    data class Reply(val comment: Comment) : Draft()
    data class Edit(val comment: Comment) : Draft()
}

/** One clip's discussion. It outlives rotation, with the text being written. */
class CommentsModel(
    private val clipId: String,
    private val api: ApiClient,
    private var account: String?,
    private val drafts: CommentDrafts = MemoryDrafts(),
) : ViewModel() {
    var sort by mutableStateOf(CommentSort.Best)
        private set
    val list = PagedListModel(Comment::id) { offset: Int? -> api.comments(clipId, sort, offset ?: 0) }

    /** The server still sends these people's comments, so the app hides them. */
    var blocked by mutableStateOf(emptySet<String>())
    var collapsed by mutableStateOf(emptySet<String>())

    /** The threads opened from the list, the one on screen last. */
    var threads by mutableStateOf(emptyList<String>())
    var draft by mutableStateOf<Draft>(Draft.New)
    var text by mutableStateOf(saved(draft))
        private set
    var isPosting by mutableStateOf(false)
    /** Counts new comments at the top of the list, so the screen can show each one. */
    var postedOnTop by mutableStateOf(0)
        private set
    var loadingReplies by mutableStateOf(emptySet<String>())
        private set
    var reporting by mutableStateOf<String?>(null)

    init {
        loadBlocked()
    }

    fun show(next: CommentSort) {
        if (next == sort) return
        sort = next
        list.restart()
    }

    /** Signing in brings this person's own votes and blocked list. */
    fun signedInAs(next: String?) {
        if (next == account) return
        account = next
        list.reload()
        loadBlocked()
    }

    private fun loadBlocked() {
        if (account == null) {
            blocked = emptySet()
            return
        }
        viewModelScope.launch {
            try {
                blocked = api.blockedUsers(0, 100).items.map { it.id }.toSet()
            } catch (_: ApiError) {
            }
        }
    }

    private fun change(id: String, edit: (Comment) -> Comment) = list.update { it.change(id, edit) }

    fun write(next: Draft) {
        draft = next
        text = if (next is Draft.Edit) atEnd(next.comment.content) else saved(next)
    }

    /** Takes what is in the box and, unless it edits a sent comment, keeps it for next time. */
    fun type(value: TextFieldValue) {
        text = value
        key(draft)?.let { drafts[it] = value.text }
    }

    private fun key(draft: Draft) = when (draft) {
        Draft.New -> clipId
        is Draft.Reply -> "$clipId/${draft.comment.id}"
        is Draft.Edit -> null
    }

    private fun saved(draft: Draft) = atEnd(key(draft)?.let { drafts[it] }.orEmpty())

    private fun atEnd(text: String) = TextFieldValue(text, TextRange(text.length))

    /** Posts, replies or saves, depending on [draft], then empties the box. */
    suspend fun submit() {
        val content = text.text.trim()
        val sent = draft
        when (val current = sent) {
            Draft.New -> {
                val posted = api.postComment(clipId, content, null)
                list.update { listOf(posted) + it }
                postedOnTop++
            }
            is Draft.Reply -> {
                val parent = current.comment.id
                val posted = api.postComment(clipId, content, parent)
                collapsed -= parent
                change(parent) { it.withReplies(listOf(posted)).copy(replyCount = (it.replyCount ?: 0) + 1) }
            }
            is Draft.Edit -> {
                api.editComment(current.comment.id, content)
                change(current.comment.id) { it.copy(content = content, isEdited = true) }
            }
        }
        key(sent)?.let { drafts[it] = "" }
        // Someone who has moved on to another comment keeps what they are writing.
        if (draft == sent) write(Draft.New)
    }

    suspend fun loadReplies(comment: Comment) {
        loadingReplies += comment.id
        try {
            val found = api.replies(comment.id, comment.children.size)
            change(comment.id) {
                val filled = it.withReplies(found)
                if (found.isEmpty()) filled.copy(replyCount = filled.children.size) else filled
            }
        } finally {
            loadingReplies -= comment.id
        }
    }

    suspend fun vote(id: String, vote: Int) {
        val previous = list.items.orEmpty().find(id)?.userVote ?: 0
        change(id) { it.withVote(vote) }
        try {
            api.voteOnComment(id, vote)
        } catch (error: ApiError) {
            change(id) { it.withVote(previous) }
            throw error
        }
    }

    suspend fun delete(comment: Comment, isOwn: Boolean) {
        api.deleteComment(comment.id)
        change(comment.id) { it.copy(content = if (isOwn) "[deleted]" else "[removed]", isRemoved = true) }
    }
}
