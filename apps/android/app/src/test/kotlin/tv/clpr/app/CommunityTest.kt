package tv.clpr.app

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CommunityTest {
    @Test
    fun marksOnlyAPlainSignInAsSomeoneWhoMayBeNew() = runBlocking {
        val session = Session(StubApi(200 to VIEWER_JSON).client, CoroutineScope(Dispatchers.Unconfined))
        session.prompt = Session.Prompt("save this clip")
        session.signIn(Tokens("a", "r", 900))
        assertNull(session.newcomer)
        session.prompt = Session.Prompt()
        session.signIn(Tokens("a", "r", 900))
        assertEquals(viewer.id, session.newcomer)
    }

    @Test
    fun formatsWhatIsSelected() {
        fun apply(format: MarkdownFormat, text: String, start: Int, end: Int = start) =
            format.apply(TextFieldValue(text, TextRange(start, end))).let { it.text to it.selection }
        assertEquals("a **word** here" to TextRange(4, 8), apply(MarkdownFormat.Bold, "a word here", 2, 6))
        assertEquals("**" to TextRange(1), apply(MarkdownFormat.Italic, "", 0))
        assertEquals("see [this](https://)" to TextRange(11, 19), apply(MarkdownFormat.Link, "see this", 4, 8))
        assertEquals("one\n> two" to TextRange(7), apply(MarkdownFormat.Quote, "one\ntwo", 5))
        assertEquals("> one" to TextRange(2), apply(MarkdownFormat.Quote, "one", 0))
    }

    @Test
    fun keepsADraftForTheClipAndOneForEachReply() = runBlocking {
        val drafts = MemoryDrafts()
        val comment = Comment(
            "c1", "u1", "Hello", voteScore = 0, isEdited = false, isRemoved = false,
            createdAt = kotlin.time.Clock.System.now(), authorUsername = "friend", authorDisplayName = "Friend",
        )
        fun model(clip: String = "clip") = CommentsModel(clip, StubApi().client, account = null, drafts)
        model().run {
            type(TextFieldValue("For the clip"))
            write(Draft.Reply(comment))
            assertEquals("", text.text)
            type(TextFieldValue("For a reply"))
            write(Draft.New)
            assertEquals("For the clip", text.text)
        }
        model().run {
            assertEquals("For the clip", text.text)
            write(Draft.Reply(comment))
            assertEquals("For a reply", text.text)
        }
        assertEquals("", model("another").text.text)
    }
}

