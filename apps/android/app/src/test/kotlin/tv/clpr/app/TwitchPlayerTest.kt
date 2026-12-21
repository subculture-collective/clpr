package tv.clpr.app

import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TwitchPlayerTest {
    @Test
    fun neverShrinksBelowTwitchsMinimum() {
        assertNull(twitchPlayerSize(DpSize(399.dp, 800.dp)))
        assertNull(twitchPlayerSize(DpSize(800.dp, 299.dp)))
        assertEquals(DpSize(412.dp, 300.dp), twitchPlayerSize(DpSize(412.dp, 800.dp)))
        assertEquals(DpSize(800.dp, 340.dp), twitchPlayerSize(DpSize(800.dp, 340.dp)))
        assertEquals(DpSize(800.dp, 450.dp), twitchPlayerSize(DpSize(800.dp, 1200.dp)))
    }

    @Test
    fun embedsTheClipUnderTheClprDomain() {
        val html = twitchPlayerHtml("A\"><b>")
        assertTrue(html, "clip=A%22%3E%3Cb%3E&amp;parent=clpr.tv&amp;autoplay=true&amp;muted=false\"" in html)
    }
}
