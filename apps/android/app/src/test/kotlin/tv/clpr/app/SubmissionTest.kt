package tv.clpr.app

import kotlinx.coroutines.runBlocking
import okhttp3.RequestBody.Companion.toRequestBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private const val SUBMISSION = """{"id": "00000000-0000-4000-8000-000000000021", "title": "A great play",
    "status": "pending", "broadcaster_name": "Fixture Channel", "tags": ["funny"],
    "created_at": "2026-12-23T00:29:44.460470075-06:00"}"""

/** Submitting clips. */
class SubmissionTest {
    @Test
    fun readsClipAddresses() {
        mapOf(
            "https://clips.twitch.tv/Good-Clip_1?featured=false" to "https://clips.twitch.tv/Good-Clip_1",
            "clips.twitch.tv/Slug" to "https://clips.twitch.tv/Slug",
            "https://www.twitch.tv/channel/clip/Slug?t=1" to "https://clips.twitch.tv/Slug",
            "https://m.twitch.tv/clip/Slug" to "https://clips.twitch.tv/Slug",
            "https://youtu.be/abc" to "https://youtu.be/abc",
            "kick.com/someone?clip=clip_1" to "https://kick.com/someone?clip=clip_1",
        ).forEach { (typed, sent) -> assertEquals(typed, sent, ClipAddress.of(typed)?.link) }
        listOf(
            "https://example.com/clip", "https://www.twitch.tv/channel", "https://clips.twitch.tv/embed",
            "https://nottwitch.tv/clip/Slug", "https://twitch.tv.example.com/x/clip/Slug", "clpr://submit",
            "https://youtube.com", "just words",
        ).forEach { assertEquals(it, ClipAddress.Unsupported, ClipAddress.of(it)) }
        assertNull(ClipAddress.of("  "))
    }

    @Test
    fun makesTagsTheServerAccepts() {
        assertEquals("just-chatting", SubmissionDraft.tag("  Just Chatting! "))
        assertEquals("pokmon-go", SubmissionDraft.tag("Pokémon -- GO"))
        assertNull(SubmissionDraft.tag("x"))
        assertEquals(50, SubmissionDraft.tag("a".repeat(80))?.length)
        var draft = SubmissionDraft()
        repeat(12) { draft = draft.addTag("tag $it") }
        assertEquals(10, draft.addTag("Tag 1").tags.size)
    }

    @Test
    fun fillsFromTwitchWithoutOverwritingWhatWasTyped() {
        val preview = ClipPreview("From Twitch", "S", "Just Chatting", 1)
        val filled = SubmissionDraft().fill(preview, "a")
        assertEquals("From Twitch" to listOf("just-chatting"), filled.title to filled.tags)
        assertEquals(SubmissionDraft(), filled.dropSuggestions(unlessFor = "b"))
        val typed = SubmissionDraft(title = "Mine", tags = listOf("my-tag")).fill(preview, "a").dropSuggestions(null)
        assertEquals("Mine" to listOf("my-tag"), typed.title to typed.tags)
    }

    @Test
    fun saysWhatWentWrong() {
        val twitch = ClipAddress.of("clips.twitch.tv/A")
        fun problem(status: Int, message: String?) = ApiError.Server(status, message).submissionProblem(twitch)
        assertEquals("This clip is already pending review.", problem(400, "This clip is already pending review"))
        assertEquals(ClipAddress.ADVICE, problem(400, "unsupported source/platform"))
        assertTrue("may already be waiting" in problem(500, "Failed to submit clip"))
        assertTrue("aren't available" in problem(503, "Hosted uploads are not configured"))
        assertTrue("temporarily unavailable" in problem(503, null))
        assertTrue("Try again after" in ApiError.RateLimited(1_798_000_000).submissionProblem(twitch))
        assertEquals("Too many tries. Wait a while and try again.", ApiError.RateLimited(30).submissionProblem(twitch))
    }

    @Test
    fun sendsTheDraft() = runBlocking {
        val api = StubApi(201 to """{"submission": $SUBMISSION}""")
        val draft = SubmissionDraft("ignored", " A great play ", listOf("funny"), isMature = true, reason = " ")
        val sent = api.client.submit(draft, "https://clips.twitch.tv/A")
        assertEquals("Waiting for review", sent.statusText)
        assertEquals(
            listOf(
                """POST submissions {"clip_url":"https://clips.twitch.tv/A","custom_title":"A great play",""" +
                    """"tags":["funny"],"is_nsfw":true}""",
            ),
            api.sent,
        )
    }

    @Test
    fun uploadsAVideoWithTheDraft() = runBlocking {
        val api = StubApi(201 to """{"submission": $SUBMISSION}""")
        val video = PickedVideo("play.mp4", 6, "video/mp4") { "frames".byteInputStream() }
        val model = SubmitModel(api.client, SubmissionDraft(title = "A title"), {})
        model.choose(Source.Video)
        model.choose(video)
        assertTrue(model.canSubmit)
        api.client.uploadVideo(model.draft, video.name, "frames".toRequestBody())
        val sent = api.sent.single()
        assertTrue(sent.startsWith("POST submissions/upload --"))
        assertTrue("name=\"custom_title\"" in sent && "A title" in sent)
        assertTrue("name=\"file\"; filename=\"play.mp4\"" in sent && "frames" in sent)
    }

    @Test
    fun putsTheTotalsBeforeTheFirstPage() = runBlocking {
        val api = StubApi(
            listOf(
                Stub(
                    "GET submissions", 200,
                    """{"data": [$SUBMISSION], "meta": {"page": 1, "limit": 20, "total": 21, "total_pages": 2}}""",
                ),
                Stub(
                    "GET submissions/stats", 200,
                    """{"data": {"total_submissions": 21, "approved_count": 1, "rejected_count": 0,
                    "pending_count": 20, "approval_rate": 4.8}}""",
                ),
            ),
        )
        val page = api.client.submissions(1)
        assertEquals(listOf("stats", "00000000-0000-4000-8000-000000000021"), page.items.map { it.id })
        assertEquals(2, page.next)
    }

    @Test
    fun saysAClipIsAlreadyThere() = runBlocking {
        val api = StubApi(
            listOf(
                Stub(
                    "GET submissions/check/A", 200,
                    """{"exists": true, "can_be_claimed": false, "clip": {"id": "there"}}""",
                ),
                Stub("GET submissions/metadata", 502, """{"error": "Twitch"}"""),
            ),
        )
        var saved: SubmissionDraft? = null
        val model = SubmitModel(
            api.client, SubmissionDraft("https://clips.twitch.tv/old"), { saved = it },
            shared = "Watch this https://clips.twitch.tv/A so good",
        )
        assertEquals("https://clips.twitch.tv/A", saved?.link)
        model.lookUp()
        assertEquals(Check.AlreadyOnClpr("there"), model.check)
        assertFalse(model.canSubmit)
    }

    @Test
    fun asksBeforeASharedClipReplacesWhatWasTyped() {
        val old = SubmissionDraft("https://clips.twitch.tv/old", title = "From Twitch", suggestedTitle = "From Twitch",
            suggestedFor = "https://clips.twitch.tv/old")
        var model = SubmitModel(StubApi().client, old, {}, shared = "https://youtu.be/new")
        assertNull(model.offered)
        assertEquals(SubmissionDraft("https://youtu.be/new"), model.draft)

        val typed = old.copy(reason = "Because")
        model = SubmitModel(StubApi().client, typed, {}, shared = "https://youtu.be/new")
        assertEquals("https://youtu.be/new", model.offered)
        assertEquals(typed, model.draft)
        model.keepDraft()
        assertTrue(model.take(old.link))
        assertNull(model.offered)
        assertEquals(typed, model.draft)
        model.startOver("https://youtu.be/new")
        assertEquals(SubmissionDraft("https://youtu.be/new"), model.draft)
    }
}
