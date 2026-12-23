package tv.clpr.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UploadedClipTest {
    @Test
    fun choosesThePlayerByWhereTheClipIsFrom() {
        val clip = json.decodeFromString<Envelope<Clip>>(fixture("clip-detail")).data!!
        assertEquals(Clip.Player.Twitch, clip.player)
        assertEquals("Twitch", clip.origin)
        val external = clip.copy(sourceType = "external", sourcePlatform = "youtube")
        assertEquals(Clip.Player.None, external.player)
        assertEquals("YouTube", external.origin)
        val upload = clip.copy(sourceType = "upload", videoUrl = "/api/v1/clips/1/media", duration = null, durationSeconds = 42.0)
        assertEquals(Clip.Player.Video, upload.player)
        assertNull(upload.origin)
        assertEquals("0:42", upload.lengthText)
    }
}
