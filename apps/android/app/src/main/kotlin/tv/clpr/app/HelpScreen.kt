package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

/** Pages of clpr.tv that the app opens in the browser. */
object Website {
    const val ABOUT = "https://clpr.tv/about"
    const val COPYRIGHT = "https://clpr.tv/legal/dmca"
    const val GUIDES = "https://clpr.tv/docs"
    const val PRIVACY = "https://clpr.tv/privacy"
    const val RULES = "https://clpr.tv/community-rules"
    const val SETTINGS = "https://clpr.tv/settings"
    const val TERMS = "https://clpr.tv/terms"

    fun clip(id: String) = "https://clpr.tv/clip/$id"
    fun playlist(id: String) = "https://clpr.tv/playlists/$id"
    fun comment(id: String, clipId: String) = "https://clpr.tv/clip/$clipId#comment-$id"
    fun clipRoom(channel: String) = "https://clpr.tv/streamer-tools/$channel/clips"
    fun user(username: String) = "https://clpr.tv/user/$username"
}

@Composable
fun HelpScreen(onBack: () -> Unit) = Screen("Help and privacy", onBack) { modifier ->
    var isWriting by rememberSaveable { mutableStateOf(false) }
    if (isWriting) ContactForm { isWriting = false }
    Column(
        modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Heading("Contact us")
        Paragraph(
            "Send us a question, an idea or a problem. To report a clip, open it and tap Report this clip. " +
                "To report or block someone, use the menu on their profile or comment.",
        )
        SecondaryButton("Write to us") { isWriting = true }
        Heading("About clpr", Modifier.padding(top = 12.dp))
        Paragraph("These open in your browser.")
        WebButton("What clpr is", Website.ABOUT)
        WebButton("Guides", Website.GUIDES)
        WebButton("Community rules", Website.RULES)
        WebButton("Terms of service", Website.TERMS)
        WebButton("Copyright claims", Website.COPYRIGHT)
        // Keep this in step with the website's privacy page and the iOS app.
        Heading("What this app sends", Modifier.padding(top = 12.dp))
        Paragraph("There are no analytics or ads in this app, and you can watch without an account.")
        Paragraph(
            "clpr.tv receives your IP address and device type with each request. It stores the words you search for, " +
                "linked to your account while you're signed in. Saved searches stay on this device.",
        )
        Paragraph(
            "If you sign in, clpr.tv receives your Twitch name, picture and email address, and stores what you do with " +
                "your account, like follows, votes, comments, reports, blocked users, profile details, playlists, saved " +
                "clips, the clips you watch, your settings and the changes you make to clips, clip rooms and webhooks. The " +
                "app keeps your sign-in encrypted on this device, outside backups. A comment you have written and " +
                "not sent stays on this device.",
        )
        Paragraph("If you moderate, clpr.tv records your decisions and the reasons you write, under your account.")
        Paragraph("If you write to us, clpr.tv keeps your message and email address so that we can answer.")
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
