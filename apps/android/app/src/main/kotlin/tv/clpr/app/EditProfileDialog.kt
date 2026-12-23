package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.launch

/** The server's limits. */
private const val NAME_LIMIT = 100
private const val BIO_LIMIT = 500
private const val LINK_LIMIT = 255

/** A full-screen form for your own profile. */
@Composable
fun EditProfileDialog(profile: Profile, onSaved: () -> Unit, onDismiss: () -> Unit) {
    val session = LocalSession.current
    val scope = rememberCoroutineScope()
    val links = remember { profile.links }
    var displayName by rememberSaveable { mutableStateOf(profile.displayName) }
    var bio by rememberSaveable { mutableStateOf(profile.bio.orEmpty()) }
    var website by rememberSaveable { mutableStateOf(links.website.orEmpty()) }
    var twitch by rememberSaveable { mutableStateOf(links.twitch.orEmpty()) }
    var youtube by rememberSaveable { mutableStateOf(links.youtube.orEmpty()) }
    var twitter by rememberSaveable { mutableStateOf(links.twitter.orEmpty()) }
    var discord by rememberSaveable { mutableStateOf(links.discord.orEmpty()) }
    var isSaving by remember { mutableStateOf(false) }
    var problem by remember { mutableStateOf<String?>(null) }

    fun save() {
        if (website.isNotEmpty() && !website.startsWith("https://") && !website.startsWith("http://")) {
            problem = "Enter a whole web address, like https://example.com."
            return
        }
        isSaving = true
        problem = null
        scope.launch {
            try {
                session.api.updateProfile(displayName.trim(), bio.trim())
                fun entered(text: String) = text.ifEmpty { null }
                val changed = SocialLinks(
                    entered(twitter), entered(twitch), entered(discord), entered(youtube), entered(website),
                )
                if (changed != links) session.api.updateSocialLinks(changed)
                session.refreshAccount()
                onSaved()
                onDismiss()
                session.show("Profile saved.")
            } catch (error: ApiError) {
                problem = "Couldn't save your profile. ${error.advice}"
            }
            isSaving = false
        }
    }

    @Composable
    fun Field(
        label: String, value: String, limit: Int, onChange: (String) -> Unit, placeholder: String,
        keyboard: KeyboardOptions = KeyboardOptions(autoCorrectEnabled = false), lines: Int = 1,
        supporting: String? = null,
    ) {
        OutlinedTextField(
            value, { onChange(it.take(limit)) }, Modifier.fillMaxWidth(), textStyle = Theme.body,
            label = { Text(label, style = Theme.body) },
            placeholder = { Text(placeholder, style = Theme.body) },
            supportingText = supporting?.let { { Text(it, style = Theme.data) } },
            keyboardOptions = keyboard, singleLine = lines == 1, minLines = lines, shape = RectangleShape,
        )
    }

    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Screen("Edit profile", onDismiss) { modifier ->
            Column(
                modifier.fillMaxWidth().imePadding().verticalScroll(rememberScrollState()).padding(16.dp),
                Arrangement.spacedBy(12.dp),
            ) {
                val words = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences)
                Field(
                    "Display name", displayName, NAME_LIMIT, { displayName = it }, "Your name",
                    KeyboardOptions(capitalization = KeyboardCapitalization.Words),
                    supporting = "This is how your name appears. Your picture comes from Twitch.",
                )
                Field(
                    "Bio", bio, BIO_LIMIT, { bio = it }, "Tell us about yourself", words, lines = 4,
                    supporting = "${bio.length}/$BIO_LIMIT characters",
                )
                Text("Social links", Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                Field(
                    "Website", website, LINK_LIMIT, { website = it }, "https://example.com",
                    KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
                )
                Field("Twitch", twitch, LINK_LIMIT, { twitch = it }, "Username")
                Field("YouTube", youtube, LINK_LIMIT, { youtube = it }, "Handle or address")
                Field("X", twitter, LINK_LIMIT, { twitter = it }, "Username")
                Field("Discord", discord, LINK_LIMIT, { discord = it }, "Username")
                problem?.let { Text(it, color = Theme.warning, style = Theme.body) }
                PrimaryButton(
                    "Save profile", enabled = displayName.isNotBlank(), isWorking = isSaving, onClick = ::save,
                )
            }
        }
    }
}
