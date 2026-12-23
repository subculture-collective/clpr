package tv.clpr.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The widget as the home screen draws it. */
class WidgetUiTest : UiTest() {
    @Test
    fun showsTheTopClipOrSaysThereIsNone() {
        val clip = json.decodeFromString<Envelope<Clip>>(fixture("clip-detail")).data
        // The words must be readable on the brightest picture.
        val picture = Bitmap.createBitmap(640, 360, Bitmap.Config.ARGB_8888)
        Canvas(picture).drawPaint(
            Paint().apply { shader = LinearGradient(0f, 0f, 640f, 360f, Color.YELLOW, Color.WHITE, Shader.TileMode.CLAMP) },
        )
        val shown = mutableListOf<View>()
        rule.setContent {
            Column(Modifier.padding(24.dp), Arrangement.spacedBy(24.dp)) {
                listOf(
                    { context: Context -> topClipViews(context, clip.title, clip, picture) },
                    { context -> topClipViews(context, context.getString(R.string.no_clips_today)) },
                ).forEach { views ->
                    AndroidView(
                        { context -> FrameLayout(context).apply { addView(views(context).apply(context, this).also(shown::add)) } },
                        Modifier.width(320.dp).height(170.dp),
                    )
                }
            }
        }
        rule.waitForIdle()
        val (full, empty) = shown
        assertEquals("Native contract fixture", full.findViewById<TextView>(R.id.title).text.toString())
        assertEquals("Fixture channel", full.findViewById<TextView>(R.id.channel).text.toString())
        assertEquals("No clips yet today", empty.findViewById<TextView>(R.id.title).text.toString())
        assertEquals(View.GONE, empty.findViewById<View>(R.id.channel).visibility)
        assertTrue(full.isClickable && empty.isClickable)
        shot("widget")
    }
}
