package tv.clpr.app

import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isOn
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"

class CreatorUiTest : UiTest() {
    private val account = viewer.copy(twitchId = "42")
    private val detail = json.parseToJsonElement(fixture("clip-detail")).jsonObject.getValue("data").jsonObject

    private fun basics() = listOf(
        Stub(null, 200, fixture("clips-populated")),
        Stub("GET auth/me", 200, VIEWER_JSON.replace("{\"id\"", "{\"twitch_id\": \"42\", \"id\"")),
        Stub("GET creators/42/clips", 200, """{"data": [$detail], "meta": {"has_next": false}}"""),
    )

    @Test
    fun managesClips() {
        val controls = """{"data": {"excluded": false, "featured": false}}"""
        val placement = """{"edition_date": "2026-11-09", "series_slug": "overall", "series_name": "All of clpr",
            "position": 2, "clip_id": "$CLIP", "title": "Placed clip", "countdown": {"youtube_video_id": "abc",
            "view_count": 1200}}"""
        val pack = """{"id": "a", "week_start": "2026-11-09", "status": "ready", "bytes": 24000000, "clip_count": 3,
            "expires_at": "2026-11-23T12:00:00Z", "download_url": "https://clpr.test/pack.zip"}"""
        val api = launch(
            basics() + listOf(
                Stub("PUT clips/$CLIP/metadata", 200, "{}"),
                Stub("PUT clips/$CLIP/visibility", 200, "{}"),
                Stub("GET users/me/countdowns", 200, controls),
                Stub("GET users/me/countdowns/placements", 200, """{"data": [$placement]}"""),
                Stub("PUT users/me/countdowns/exclusion", 200, """{"data": {"excluded": true, "featured": false}}"""),
                Stub("GET users/me/clip-packs", 200, """{"data": [$pack]}"""),
            ),
            account,
        )
        openDashboard()
        shot("dashboard")
        checkAccessibility()

        tap(hasContentDescription("More for Native contract fixture"))
        tap(hasText("Rename"))
        val title = hasSetTextAction() and hasText("Title")
        waitFor(title)
        rule.onNode(title).performTextReplacement(" A better title ")
        shot("rename")
        checkAccessibility()
        tap(hasText("Save"))
        waitFor(hasText("Title saved."))
        waitFor(row("A better title"))
        assertTrue("""PUT clips/$CLIP/metadata {"title":"A better title"}""" in api.sent)

        tap(hasContentDescription("More for A better title"))
        tap(hasText("Hide clip"))
        waitFor(hasContentDescription("A better title, Hidden", substring = true))
        waitFor(hasText("Clip hidden."))
        assertTrue("""PUT clips/$CLIP/visibility {"is_hidden":true}""" in api.sent)
        shot("hidden clip")

        tap(hasText("Countdowns"))
        waitFor(hasText("Leave my clips out"))
        waitFor(hasContentDescription("Placed clip, #2", substring = true))
        shot("countdowns")
        checkAccessibility()
        tap(isToggleable() and hasText("Leave my clips out"))
        waitFor(hasText("Leave your clips out?"))
        shot("leave out")
        tap(hasText("Leave my clips out") and hasAnyAncestor(isDialog()))
        waitFor(isToggleable() and hasText("Leave my clips out") and isOn())
        assertTrue("""PUT users/me/countdowns/exclusion {"excluded":true}""" in api.sent)

        tap(hasText("Clip packs"))
        waitFor(hasText("Week of Nov 9, 2026"))
        waitFor(hasText("Download"))
        shot("clip packs")
        checkAccessibility()
    }

    @Test
    fun readsAnalytics() {
        val path = "GET creators/Fixture%20creator/analytics"
        val ranked = JsonObject(detail + ("views" to JsonPrimitive(40)) + ("engagement_rate" to JsonPrimitive(0.075)))
        val points = (1..9).joinToString { """{"date": "2026-11-0${it}T00:00:00Z", "value": ${it * 3}}""" }
        val api = launch(
            basics() + listOf(
                Stub(
                    "$path/overview", 200,
                    """{"total_clips": 4, "total_views": 1234, "total_upvotes": 12, "total_comments": 3,
                        "avg_engagement_rate": 0.0125, "follower_count": 7}""",
                ),
                Stub("$path/clips", 200, """{"clips": [$ranked]}"""),
                Stub("$path/trends", 200, """{"data": [$points]}"""),
                Stub(
                    "$path/audience", 200,
                    """{"top_countries": [{"country": "DE", "view_count": 60, "percentage": 60}],
                        "device_types": [{"device_type": "mobile", "view_count": 75, "percentage": 75}],
                        "total_views": 100}""",
                ),
            ),
            account,
        )
        openDashboard()
        tap(hasText("Analytics"))
        waitFor(hasText("Total views", substring = true))
        shot("analytics")
        checkAccessibility()
        tap(hasText("By votes"))
        rule.waitUntil(10_000) { api.requests.any { it.queryParameter("sort") == "votes" } }
        scrollTo(hasText("135 in total. Most on Nov 9: 27.", substring = true))
        shot("trends")
        checkAccessibility()
        scrollTo(hasText("Germany", substring = true))
        shot("audience")
        checkAccessibility()
        assertEquals(10, api.requests.count { it.encodedPath.contains("/analytics/") })
    }

    /** GLmood1 made one clip on the disposable API; it ends as it began. */
    @Test
    fun managesAClipLive() {
        val session = launchLive("mobile-admin")
        val clip = runBlocking { session.api.clipsMadeBy("32451131", 1) }.items.single()
        try {
            openTab("Search")
            waitFor(hasText("Find a clip"))
            rule.onNode(hasSetTextAction()).performTextInput(clip.title)
            rule.onNode(hasSetTextAction()).performImeAction()
            tap(row(clip.title), 30_000)
            val channel = hasContentDescription("Creator, GLmood1")
            waitFor(channel, 30_000)
            rule.onNode(channel).performScrollTo().performClick()
            tap(hasText("Manage"), 30_000)
            waitFor(row(clip.title), 30_000)
            shot("live dashboard")

            tap(hasContentDescription("More for ${clip.title}"))
            tap(hasText("Rename"))
            val title = hasSetTextAction() and hasText("Title")
            waitFor(title)
            rule.onNode(title).performTextReplacement("${clip.title} check")
            tap(hasText("Save"))
            waitFor(row("${clip.title} check"), 30_000)

            tap(hasContentDescription("More for ${clip.title} check"))
            tap(hasText("Hide clip"))
            waitFor(hasText("Clip hidden."), 30_000)
            shot("live hidden clip")
            tap(hasContentDescription("More for ${clip.title} check"))
            tap(hasText("Show clip"))
            waitFor(hasText("Clip is public again."), 30_000)

            tap(hasText("Analytics"))
            waitFor(hasText("Top clips"), 30_000)
            shot("live analytics")
        } finally {
            runBlocking {
                session.api.rename(clip.id, clip.title)
                session.api.setHidden(clip.id, false)
            }
        }
    }

    @Test
    fun runsAClipRoom() {
        val waiting = "00000000-0000-4000-8000-000000000002"
        fun item(id: String) = """{"id": "$id", "clip": $detail, "source_url": "https://clips.twitch.tv/a",
            "source_type": "twitch", "twitch_username": "fan", "detected_at": "2026-11-09T12:00:00Z"}"""
        val room = """{"id": "$CLIP", "twitch_channel": "viewer", "approval_mode": "manual", "is_active": true,
            "submissions_open": false}"""
        val api = launch(
            basics() + listOf(
                Stub(
                    "GET streamer-clip-rooms/viewer", 200,
                    """{"data": {"room": $room, "pending_items": [${item(waiting)}], "approved_items": [${item(CLIP)}]}}""",
                ),
                Stub("GET twitch/auth/status", 200, """{"bot_authorized": true, "clip_download_authorized": true}"""),
                // A refusal in the server's own words is shown as it is.
                Stub(
                    "POST streamer-clip-rooms/$CLIP/items/$waiting/approve", 409,
                    """{"error": {"code": "DECIDED", "message": "That clip was already decided."}}""",
                ),
                Stub("PUT streamer-clip-rooms/viewer/submissions", 200, "{}"),
            ),
            account,
        )
        openTab("You")
        openRow("Creator tools")
        openRow("Clip room")
        waitFor(hasText("Listener active"))
        shot("clip room")
        checkAccessibility()

        scrollTo(hasText("Start timer"))
        tap(hasText("Start timer"))
        rule.waitUntil(10_000) {
            """PUT streamer-clip-rooms/viewer/submissions {"enabled":true,"duration_minutes":10}""" in api.sent
        }
        val approve = hasContentDescription("Approve Native contract fixture")
        scrollTo(approve)
        tap(approve)
        waitFor(hasText("That clip was already decided."))
        scrollTo(row("Native contract fixture"))
        shot("clip room lists")
        checkAccessibility()
        // The stub can't open a socket, so the room says so and keeps reading.
        assertTrue("GET streamer-clip-rooms/$CLIP/ws" in api.sent)
    }

    @Test
    fun managesWebhooks() {
        val hook = """{"id": "$CLIP", "url": "https://example.com/hook", "events": ["clip.approved"], "is_active": true,
            "created_at": "2026-11-09T12:00:00Z", "target_type": "generic"}"""
        val delivery = """{"id": "d", "event_type": "clip.approved", "status": "failed", "http_status_code": 500,
            "error_message": "Server error", "attempt_count": 5, "max_attempts": 5, "created_at": "2026-11-09T12:00:00Z"}"""
        val api = launch(
            basics() + listOf(
                Stub("GET webhooks", 200, """{"data": [$hook]}"""),
                Stub(
                    "GET webhooks/events", 200,
                    """{"data": ["clip.approved", "daily.top_clips"], "meta": {"discord_events": ["daily.top_clips"]}}""",
                ),
                Stub("POST webhooks", 201, """{"data": $hook, "secret": "made-up-secret"}"""),
                Stub("GET webhooks/$CLIP", 200, """{"data": $hook}"""),
                Stub("GET webhooks/$CLIP/deliveries", 200, """{"data": [$delivery], "meta": {"limit": 20, "page": 1, "total": 1, "total_pages": 1}}"""),
                Stub("DELETE webhooks/$CLIP", 200, "{}"),
            ),
            account,
        )
        openTab("You")
        openRow("Creator tools")
        openRow("Webhooks")
        waitFor(row("https://example.com/hook"))
        shot("webhooks")
        checkAccessibility()

        addWebhook("https://example.com/new") {
            shot("webhook form")
            checkAccessibility()
        }
        waitFor(hasText("made-up-secret"))
        shot("webhook secret")
        checkAccessibility()
        tap(hasText("Copy secret"))
        waitFor(hasText("Copied"))
        tap(hasText("I've saved it"))
        assertTrue(
            """POST webhooks {"url":"https://example.com/new","events":["clip.approved"],"description":"","target_type":"generic"}"""
                in api.sent,
        )

        tap(row("https://example.com/hook"))
        waitFor(hasText("clip.approved · Failed", substring = true))
        shot("webhook")
        checkAccessibility()
        deleteWebhook()
        waitFor(row("https://example.com/hook"))
        assertTrue("DELETE webhooks/$CLIP" in api.sent)
    }

    /**
     * Makes a webhook on the disposable API and deletes it again. The clip room can't be opened from
     * the app there, as the test accounts' names are not Twitch channel names, so it is only read.
     */
    @Test
    fun managesAWebhookLive() {
        val session = launchLive("mobile-streamer")
        val url = "https://example.com/clpr-android-check"
        try {
            assertEquals("mobilestreamer", runBlocking { session.api.clipRoom("mobilestreamer") }.room.twitchChannel)
            runBlocking { session.api.roomAccess() }

            openTab("You")
            openRow("Creator tools")
            openRow("Webhooks")
            tap(hasContentDescription("Add webhook"), 30_000)
            fillWebhook(url)
            tap(hasText("I've saved it"), 30_000)
            tap(row(url), 30_000)
            // Below the header, where the list doesn't draw it until scrolled to.
            waitFor(hasText("Deliveries"), 30_000)
            rule.waitUntil(30_000) { runCatching { scrollTo(hasText("No deliveries yet")) }.isSuccess }
            shot("live webhook")
            deleteWebhook()
            rule.waitUntil(30_000) { runBlocking { session.api.webhooks() }.none { it.url == url } }
        } finally {
            runBlocking { session.api.webhooks().filter { it.url == url }.forEach { session.api.deleteWebhook(it.id) } }
        }
    }

    private fun addWebhook(url: String, beforeSaving: () -> Unit) {
        tap(hasContentDescription("Add webhook"))
        fillWebhook(url, beforeSaving)
    }

    private fun fillWebhook(url: String, beforeSaving: () -> Unit = {}) {
        val field = hasSetTextAction() and hasText("Webhook URL")
        waitFor(field, 30_000)
        rule.onNode(field).performTextInput(url)
        rule.onNode(isToggleable() and hasText("clip.approved")).performScrollTo().performClick()
        beforeSaving()
        submit("Create")
    }

    private fun deleteWebhook() {
        scrollTo(hasText("Delete webhook"))
        tap(hasText("Delete webhook"))
        waitFor(hasText("Delete this webhook?"))
        tap(hasText("Delete webhook") and hasAnyAncestor(isDialog()))
    }

    private fun openDashboard() {
        openTab("You")
        openRow("Creator tools")
        shot("creator tools")
        openRow("Creator dashboard")
        waitFor(row("Native contract fixture"))
    }

    private fun row(start: String) = hasContentDescription("$start, ", substring = true) and hasClickAction()

    private fun scrollTo(matcher: SemanticsMatcher) {
        rule.onNode(hasScrollToNodeAction()).performScrollToNode(matcher)
    }
}
