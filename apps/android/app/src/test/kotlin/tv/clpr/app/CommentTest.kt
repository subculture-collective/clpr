package tv.clpr.app

import androidx.compose.ui.text.LinkAnnotation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class CommentTest {
    @Before
    fun setUp() = Dispatchers.setMain(UnconfinedTestDispatcher())

    @After
    fun tearDown() = Dispatchers.resetMain()

    private fun json(id: String, replies: String = "", count: Int = 0) =
        """{"id": "$id", "user_id": "someone", "content": "Hello", "vote_score": 2, "is_edited": false,
        "is_removed": false, "created_at": "2026-12-23T04:43:16.7Z", "author_username": "friend",
        "author_display_name": "Friend", "author_avatar_url": null, "reply_count": $count, "replies": [$replies]}"""

    private val page = """{"comments": [${json("top", json("reply"), 3)}], "has_more": true, "next_cursor": 1}"""

    /** Waits for the first page, which arrives on another thread. */
    private fun model(api: StubApi) = CommentsModel("clip", api.client, account = null).also { model ->
        val deadline = System.currentTimeMillis() + 5_000
        while (model.list.items == null && System.currentTimeMillis() < deadline) Thread.sleep(5)
    }

    private fun ids(comment: Comment, collapsed: Set<String> = emptySet()) =
        commentLines(comment, collapsed).map { "${it.javaClass.simpleName} ${it.comment.id}" }

    @Test
    fun loadsThreadsAndTheirMissingReplies() = runBlocking {
        val api = StubApi(200 to page, 200 to """{"replies": [], "has_more": false}""")
        val model = model(api)
        assertEquals("cursor=0&include_replies=true&limit=20&sort=best", api.requests.first().sortedQuery())
        assertEquals(1, model.list.next)
        val comment = model.list.items!!.single()
        assertEquals(listOf("Shown top", "Shown reply", "More top"), ids(comment))
        assertEquals(listOf("Shown top", "Collapsed top"), ids(comment, setOf("top")))
        model.loadReplies(comment)
        assertEquals("cursor=1&limit=50", api.requests.last().sortedQuery())
        assertEquals(0, model.list.items!!.single().missingReplies)
    }

    private fun okhttp3.HttpUrl.sortedQuery() = query!!.split("&").sorted().joinToString("&")

    @Test
    fun opensDeepThreadsOnTheirOwn() {
        var comment = json.decodeFromString<Comment>(json("4"))
        for (level in 3 downTo 0) {
            comment = json.decodeFromString<Comment>(json("$level", count = 1)).copy(replies = listOf(comment))
        }
        val lines = commentLines(comment, emptySet())
        assertEquals(5, lines.size)
        assertEquals(CommentLine.Thread(listOf(comment).find("3")!!, INDENT_LIMIT), lines.last())
    }

    @Test
    fun votesAtOnceAndTakesItBackOnFailure() = runBlocking {
        val api = StubApi(200 to page, 200 to "{}", 500 to "{}")
        val model = model(api)
        model.vote("reply", 1)
        assertEquals("POST comments/reply/vote {\"vote\":1}", api.sent.last())
        assertEquals(3, model.list.items!!.find("reply")!!.voteScore)
        assertTrue(runCatching { model.vote("reply", -1) }.exceptionOrNull() is ApiError.Server)
        assertEquals(3, model.list.items!!.find("reply")!!.voteScore)
        assertEquals(1, model.list.items!!.find("reply")!!.userVote)
    }

    @Test
    fun addsAReplyUnderItsComment() = runBlocking {
        val api = StubApi(200 to page, 201 to json("posted"))
        val model = model(api)
        model.write(Draft.Reply(model.list.items!!.find("reply")!!))
        model.type(model.text.copy(" Hello "))
        model.submit()
        assertEquals("POST clips/clip/comments {\"content\":\"Hello\",\"parent_comment_id\":\"reply\"}", api.sent.last())
        assertEquals(listOf("posted"), model.list.items!!.find("reply")!!.children.map { it.id })
        assertEquals(2, model.list.items!!.depth("posted"))
        assertEquals(Draft.New, model.draft)
        assertEquals("", model.text.text)
    }

    @Test
    fun keepsWhatIsBeingWrittenWhileAnotherCommentIsSent() = runBlocking {
        val api = StubApi(200 to page, 201 to json("posted"))
        val model = model(api)
        model.type(model.text.copy("Sent"))
        // Runs up to the request, which waits for its answer on another thread.
        val sending = launch(Dispatchers.Unconfined) { model.submit() }
        val reply = Draft.Reply(model.list.items!!.find("reply")!!)
        model.write(reply)
        model.type(model.text.copy("Still writing"))
        sending.join()
        assertEquals(reply, model.draft)
        assertEquals("Still writing", model.text.text)
        model.write(Draft.New)
        assertEquals("", model.text.text)
        model.write(reply)
        assertEquals("Still writing", model.text.text)
    }

    @Test
    fun sendsAReport() = runBlocking {
        val api = StubApi(201 to "{}")
        api.client.report(ReportTarget(ReportTarget.Kind.Comment, "top"), ReportReason.Nsfw, "")
        assertEquals(
            "POST reports {\"reportable_type\":\"comment\",\"reportable_id\":\"top\",\"reason\":\"nsfw\"}",
            api.sent.single(),
        )
    }

    @Test
    fun readsAnEmptyBlockList() = runBlocking {
        val page = StubApi(200 to """{"data": null, "pagination": {"total": 0}}""").client.blockedUsers(0)
        assertTrue(page.items.isEmpty())
        assertNull(page.next)
    }

    @Test
    fun formatsMarkdown() {
        val blocks = markdownBlocks(
            """
            # Title
            Some **bold** text with https://clpr.tv/a and [bad](javascript:alert(1)).

            > Quoted

            - one
            - two

            1. first
            """.trimIndent(),
        )
        assertEquals(
            listOf("Title", "Some bold text with https://clpr.tv/a and bad.", "Quoted", "one", "two", "first"),
            blocks.map { it.text.text },
        )
        assertEquals(listOf(null, null, null, "•", "•", "1."), blocks.map { it.marker })
        assertTrue(blocks[0].isHeading && blocks[2].isQuote)
        val links = blocks[1].text.getLinkAnnotations(0, blocks[1].text.length)
        assertEquals(listOf("https://clpr.tv/a"), links.map { (it.item as LinkAnnotation.Url).url })
    }
}
