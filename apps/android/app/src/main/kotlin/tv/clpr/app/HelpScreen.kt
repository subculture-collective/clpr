package tv.clpr.app

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** Pages of clpr.tv that the app opens in the browser. */
object Website {
    const val CONTACT = "https://clpr.tv/contact"
    const val PRIVACY = "https://clpr.tv/privacy"

    /** The contact form, filled in to report a clip. It needs no account. */
    fun report(clipId: String) = "$CONTACT?clip=$clipId"
}

@Composable
fun HelpScreen(onBack: () -> Unit) = Screen("Help and privacy", onBack) { modifier ->
    Column(
        modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Heading("Contact us")
        Paragraph("Send a question or a problem from our website. To report a clip, open it and tap Report this clip.")
        WebButton("Open the contact form", Website.CONTACT)
        // Keep this in step with the website's privacy page and the iOS app.
        Heading("What this app sends", Modifier.padding(top = 12.dp))
        Paragraph("There are no accounts, analytics or ads in this app.")
        Paragraph(
            "clpr.tv receives your IP address and device type with each request, and stores the words you search for " +
                "without linking them to you.",
        )
        Paragraph(
            "Clip pictures come from Twitch. Pressing Play loads Twitch's own player, which may set cookies and " +
                "collect data under Twitch's privacy policy.",
        )
        WebButton("Read the privacy policy", Website.PRIVACY)
        Text(
            "Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})", Modifier.padding(top = 12.dp),
            Theme.textTertiary, style = Theme.data,
        )
    }
}

@Composable
private fun Heading(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)

@Composable
private fun Paragraph(text: String) = Text(text, color = Theme.textSecondary, style = Theme.body)

/** Opens [url] outside the app. */
@Composable
fun WebButton(title: String, url: String) {
    val uriHandler = LocalUriHandler.current
    OutlinedButton(
        { uriHandler.openUri(url) },
        Modifier.fillMaxWidth().heightIn(min = 48.dp),
        shape = RectangleShape,
        border = BorderStroke(1.dp, Theme.link),
    ) { Text(title, color = Theme.link, style = Theme.title) }
}
