package tv.clpr.app

import kotlin.time.Instant
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test

class ApiClientTest {
    @Test
    fun decodesTheSharedClips() = runBlocking {
        val api = StubApi(200 to fixture("clips-populated"))
        val page = api.client.clips(3)
        val clip = page.items.single()
        assertEquals("Native contract fixture", clip.title)
        assertEquals("Fixture category", clip.gameName)
        assertEquals(42, clip.viewCount)
        assertEquals(Instant.parse("2026-11-16T12:00:00.123Z"), clip.createdAt)
        assertNull(clip.thumbnailUrl)
        assertNull(page.next)
        val url = api.requests.single()
        assertEquals("/api/v1/clips", url.encodedPath)
        assertEquals("hot", url.queryParameter("sort"))
        assertEquals("3", url.queryParameter("page"))
    }

    @Test
    fun readsPagingAndEmptyLists() = runBlocking {
        val more = fixture("clips-populated").replace("\"has_next\": false", "\"has_next\": true")
        assertEquals(2, StubApi(200 to more).client.clips(1).next)
        assertEquals(emptyList<Clip>(), StubApi(200 to fixture("clips-empty")).client.clips(1).items)
    }

    @Test
    fun decodesTheSharedClipDetail() = runBlocking {
        val api = StubApi(200 to fixture("clip-detail"))
        val clip = api.client.clip("some-id")
        assertEquals("CLPRNativeFixture", clip.twitchClipId)
        assertEquals("https://clips.twitch.tv/CLPRNativeFixture", clip.twitchClipUrl)
        assertEquals("Fixture creator", clip.creatorName)
        assertEquals("/api/v1/clips/some-id", api.requests.single().encodedPath)
    }

    @Test
    fun reportsBothErrorShapes() {
        assertEquals(ApiError.RateLimited(60), failure(429, fixture("search-rate-limited")))
        assertEquals(
            ApiError.Server(400, "Invalid submitted_by_user_id: must be a valid UUID", "INVALID_UUID"),
            failure(400, fixture("clips-invalid-query")),
        )
        assertEquals(
            ApiError.Server(404, "Clip not found or has been removed", "CLIP_NOT_FOUND"),
            failure(404, fixture("clip-removed")),
        )
        assertEquals(ApiError.Server(502, null), failure(502, "<html>"))
    }

    @Test
    fun reportsOfflineAndUnreadableResponses() {
        assertEquals(ApiError.Offline, failure(0, ""))
        assertEquals(ApiError.InvalidResponse, failure(200, "<html>"))
    }

    private fun failure(status: Int, body: String) =
        assertThrows(ApiError::class.java) { runBlocking { StubApi(status to body).client.clips(1) } }
}
