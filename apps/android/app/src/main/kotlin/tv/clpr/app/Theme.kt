package tv.clpr.app

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/** CLPR's "Tally · Ultraviolet" tokens from docs/design-system.md. */
object Theme {
    val background = Color(0xFF0E0C13)
    val surface = Color(0xFF17141F)
    val border = Color(0xFF27222F)
    val textPrimary = Color(0xFFEEEDF7)
    val textSecondary = Color(0xFFACA7BB)
    val textTertiary = Color(0xFF8F8A9C)
    val link = Color(0xFFB79BFF)
    val action = Color(0xFFA07CFF)
    val warning = Color(0xFFFFC24A)

    private val condensed = FontFamily(
        Font(R.font.barlow_condensed_bold, FontWeight.Bold),
        Font(R.font.barlow_condensed_extrabold, FontWeight.ExtraBold),
    )
    val rank = TextStyle(fontFamily = condensed, fontWeight = FontWeight.ExtraBold, fontSize = 34.sp)
    val title = TextStyle(fontFamily = condensed, fontWeight = FontWeight.Bold, fontSize = 20.sp)
    val body = TextStyle(fontFamily = FontFamily(Font(R.font.barlow_regular)), fontSize = 15.sp)
    val data = TextStyle(fontFamily = FontFamily(Font(R.font.ibm_plex_mono_medium)), fontSize = 12.sp)

    private val colors = darkColorScheme(
        primary = action, onPrimary = background, background = background, onBackground = textPrimary,
        surface = background, onSurface = textPrimary, onSurfaceVariant = textSecondary, outlineVariant = border,
    )

    @Composable
    operator fun invoke(content: @Composable () -> Unit) = MaterialTheme(colors, content = content)
}
