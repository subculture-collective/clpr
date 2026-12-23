package tv.clpr.app

import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"

class CreatorTest {
    private val clip = json.parseToJsonElement(fixture("clip-detail")).jsonObject.getValue("data").jsonObject

    @Test
    fun opensDashboardsToTheCreatorAndStaff() {
        assertTrue(viewer.copy(twitchId = "42").manages("42"))
        assertFalse(viewer.copy(twitchId = "42").manages("43"))
        assertTrue(viewer.copy(role = "moderator").manages("43"))
        assertTrue(viewer.copy(role = "admin").hasCreatorTools)
        assertFalse(viewer.hasCreatorTools)
        assertFalse(viewer.copy(twitchId = "").hasCreatorTools)
        assertEquals("42", json.decodeFromString<Account>(VIEWER_JSON.replace("{\"id\"", "{\"twitch_id\": \"42\", \"id\"")).creatorId)
    }

    @Test
    fun managesClips() = runBlocking {
        val hidden = JsonObject(clip + ("is_hidden" to JsonPrimitive(true)))
        val api = StubApi(200 to """{"data": [$hidden], "meta": {"has_next": true}}""", 200 to "{}")
        val page = api.client.clipsMadeBy("42", 2)
        assertEquals(listOf(true), page.items.map { it.isHidden })
        assertEquals(3, page.next)
        api.client.rename(CLIP, "New title")
        api.client.setHidden(CLIP, false)
        assertEquals("2", api.requests.first().queryParameter("page"))
        assertEquals(
            listOf(
                "GET creators/42/clips",
                """PUT clips/$CLIP/metadata {"title":"New title"}""",
                """PUT clips/$CLIP/visibility {"is_hidden":false}""",
            ),
            api.sent,
        )
    }

    @Test
    fun saysWhyAChangeWasRefused() {
        val removed = ApiError.Server(409, "This clip was removed for a DMCA takedown.")
        assertEquals("This clip was removed for a DMCA takedown.", removed.clipChangeRefusal(isShowing = true))
        val forbidden = ApiError.Server(403, null)
        assertEquals("This clip can't be shown again.", forbidden.clipChangeRefusal(isShowing = true))
        assertEquals("You don't have permission to change this clip.", forbidden.clipChangeRefusal())
        assertTrue(ApiError.RateLimited(60).clipChangeRefusal()!!.startsWith("You're making changes"))
        assertNull(ApiError.Offline.clipChangeRefusal())
    }

    @Test
    fun readsCountdownsAndChangesThem() = runBlocking {
        val controls = """{"broadcaster_id": "42", "excluded": true, "exclusion_source": "admin", "featured": false,
            "clip_download_authorized": false, "consent_text_version": "1"}"""
        val placement = """{"edition_date": "2026-11-09", "series_slug": "overall", "series_name": "All of clpr",
            "position": 2, "clip_id": "$CLIP", "title": "Mine", "short": {"youtube_video_id": "abc"}}"""
        val api = StubApi(
            listOf(
                Stub("GET users/me/countdowns", 200, """{"data": $controls}"""),
                Stub("GET users/me/countdowns/placements", 200, """{"data": [$placement]}"""),
                Stub(null, 200, """{"data": $controls}"""),
            ),
        )
        val status = api.client.countdownStatus()
        assertTrue(status.controls.isExcludedByStaff)
        assertEquals("views pending", status.placements.single().short?.viewsText)
        assertNull(status.placements.single().countdown)
        api.client.leaveOutOfCountdowns(false)
        api.client.stopFeaturing()
        assertEquals(
            listOf("""PUT users/me/countdowns/exclusion {"excluded":false}""", "DELETE users/me/countdowns/feature"),
            api.sent.takeLast(2),
        )
    }

    @Test
    fun saysWhatBecameOfAClipPack() = runBlocking {
        fun pack(status: String, extra: String = "") =
            """{"id": "$status", "week_start": "2026-11-09", "status": "$status", "withdrawn": false$extra}"""
        val ready = pack("ready", ""","bytes": 2500000, "clip_count": 3, "download_url": "https://clpr.test/pack.zip"""")
        val withdrawn = ready.replace("\"withdrawn\": false", "\"withdrawn\": true")
        val all = listOf(ready, withdrawn, pack("building"), pack("expired"), pack("failed")).joinToString()
        val packs = StubApi(200 to """{"data": [$all]}""").client.clipPacks()
        assertEquals("Week of Nov 9, 2026", packs.first().week)
        assertEquals("3 clips · 2.5 MB", packs.first().detail)
        assertEquals(listOf(true, false, false, false, false), packs.map { it.download != null })
        assertEquals(listOf("No longe", "Being ma", "Expired ", "Could no"), packs.drop(1).map { it.detail.take(8) })
        assertTrue(StubApi(200 to """{"data": null}""").client.clipPacks().isEmpty())
    }

    @Test
    fun readsAnalyticsBeforeASummaryExists() = runBlocking {
        val ranked = JsonObject(clip + ("views" to JsonPrimitive(1)) + ("engagement_rate" to JsonPrimitive(0.0425)))
        val points = """[{"date": "2026-11-09T00:00:00Z", "value": 4}, {"date": "2026-11-10T00:00:00Z", "value": 9}]"""
        val path = "GET creators/Some%20Name/analytics"
        val api = StubApi(
            listOf(
                Stub("$path/overview", 404, """{"error": "creator analytics not found"}"""),
                Stub("$path/clips", 200, """{"clips": [$ranked], "count": 1}"""),
                Stub(
                    "$path/audience", 200,
                    """{"top_countries": [{"country": "DE", "view_count": 5, "percentage": 50}], "device_types": null,
                        "total_views": 10}""",
                ),
                Stub(null, 200, """{"data": $points}"""),
            ),
        )
        val report = api.client.creatorReport("Some Name", ClipRanking.Votes, 7)
        assertNull(report.overview)
        assertEquals("1 view · 3 votes · 0 comments · 4.25% engagement", report.clips.single().detail)
        assertEquals("13 in total. Most on Nov 10: 9.", report.views.summary)
        assertEquals("Germany", report.audience.topCountries?.first()?.name)
    }

    @Test
    fun readsAClipRoomAndChangesIt() = runBlocking {
        fun item(id: Int, position: Int) =
            """{"id": "$id", "source_url": "https://clips.twitch.tv/a", "source_type": "twitch", "position": $position,
                "twitch_username": "fan", "detected_at": "2026-11-09T12:00:00Z"}"""
        val room = """{"id": "r", "twitch_channel": "streamer", "approval_mode": "manual", "is_active": true,
            "submissions_open": true, "submissions_close_at": "2026-11-09T12:10:00Z"}"""
        val api = StubApi(
            200 to """{"data": {"room": $room, "approved_items": [${item(3, 2)}, ${item(2, 1)}], "pending_items": null}}""",
            200 to "{}",
        )
        val found = api.client.clipRoom("streamer")
        assertEquals(listOf("2", "3"), found.approved.map { it.id })
        assertTrue(found.pending.isEmpty())
        assertEquals("Awaiting clip import", found.approved.first().title)
        assertEquals("Twitch link · @fan", found.approved.first().from)
        val closes = found.room.submissionsCloseAt!!
        assertEquals("Submissions open · 9:05", found.room.submissions(closes - 545.seconds))
        assertEquals("Submissions closed", found.room.submissions(closes))

        api.client.setListening("streamer", false)
        api.client.setSubmissions("streamer", true, 15)
        api.client.decide("2", "r", approve = false)
        api.client.order(listOf("3", "2"), "r")
        assertEquals(
            listOf(
                "POST streamer-clip-rooms/streamer/stop",
                """PUT streamer-clip-rooms/streamer/submissions {"enabled":true,"duration_minutes":15}""",
                "POST streamer-clip-rooms/r/items/2/reject",
                """PUT streamer-clip-rooms/r/items/order {"item_ids":["3","2"]}""",
            ),
            api.sent.drop(1),
        )
    }

    @Test
    fun saysWhyTheRoomRefused() {
        val bot = ApiError.Server(403, "no", "TWITCH_BOT_AUTH_REQUIRED")
        assertEquals("Authorize the clpr bot for your channel before you start the listener.", bot.roomRefusal)
        assertEquals("Room not found", ApiError.Server(404, "Room not found").roomRefusal)
        assertNull(ApiError.Offline.roomRefusal)
    }

    @Test
    fun managesWebhooks() = runBlocking {
        val webhook = """{"id": "w", "url": "https://example.com/hook", "events": ["clip.approved"], "is_active": false,
            "created_at": "2026-11-09T12:00:00Z", "target_type": "discord"}"""
        val delivery = """{"id": "d", "event_type": "clip.approved", "status": "failed", "attempt_count": 5,
            "max_attempts": 5, "created_at": "2026-11-09T12:00:00Z"}"""
        val api = StubApi(
            listOf(
                Stub("GET webhooks", 200, """{"data": null}"""),
                Stub(
                    "GET webhooks/events", 200,
                    """{"data": ["clip.approved", "daily.top_clips"], "meta": {"discord_events": ["daily.top_clips"]}}""",
                ),
                Stub("GET webhooks/w", 200, """{"data": $webhook}"""),
                Stub("GET webhooks/w/deliveries", 200, """{"data": [${List(20) { delivery }.joinToString()}], "meta": {"limit": 20, "page": 1, "total": 1, "total_pages": 1}}"""),
                Stub("POST webhooks", 201, """{"data": $webhook, "secret": "shown once"}"""),
                Stub(null, 200, "{}"),
            ),
        )
        assertTrue(api.client.webhooks().isEmpty())
        val events = api.client.webhookEvents()
        assertEquals(listOf("clip.approved", "daily.top_clips"), events.choices(forDiscord = false))
        assertEquals(listOf("daily.top_clips"), events.choices(forDiscord = true))
        assertEquals("Paused · Discord · clip.approved", api.client.webhook("w").summary)
        assertEquals("shown once", api.client.createWebhook(JsonObject(emptyMap())).secret)
        assertEquals(2, api.client.deliveries("w", 1).next)
        api.client.changeWebhook("w", JsonObject(mapOf("is_active" to JsonPrimitive(true))))
        assertEquals("""PATCH webhooks/w {"is_active":true}""", api.sent.last())
    }
}
