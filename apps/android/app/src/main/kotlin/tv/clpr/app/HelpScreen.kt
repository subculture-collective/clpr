package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** Pages of clpr.tv that the app opens in the browser. */
object Website {
    const val CONTACT = "https://clpr.tv/contact"
    const val PRIVACY = "https://clpr.tv/privacy"
    const val TERMS = "https://clpr.tv/terms"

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
        Paragraph("There are no analytics or ads in this app, and you can watch without an account.")
        Paragraph(
            "clpr.tv receives your IP address and device type with each request. It stores the words you search for, " +
                "linked to your account while you're signed in.",
        )
        Paragraph(
            "If you sign in, clpr.tv receives your Twitch name, picture and email address, and stores what you do with " +
                "your account, like votes, comments, saved clips and your settings. The app keeps your sign-in encrypted on this " +
                "device, outside backups.",
        )
        Paragraph(
            "If you submit a clip, clpr.tv receives the link or the video you pick and what you write about it. The " +
                "app reads only that video from your device, and keeps an unfinished link submission on it.",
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
    SecondaryButton(title) { uriHandler.openUri(url) }
}
