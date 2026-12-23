package tv.clpr.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull

private class Choice(val key: String, val title: String, val detail: String)

private val master = Choice("email_enabled", "Email notifications", "Turns all email notifications on or off")

private val groups = listOf(
    "Account and security" to listOf(
        Choice("notify_login_new_device", "Login from new device", "When your account is used on a new device"),
        Choice("notify_failed_login", "Failed login attempts", "When someone fails to sign in to your account"),
        Choice("notify_password_changed", "Password changed", "When your password is changed"),
        Choice("notify_email_changed", "Email verified or changed", "When your email is verified or changed"),
    ),
    "Content" to listOf(
        Choice("notify_replies", "Reply to my comment", "When someone replies to your comment"),
        Choice("notify_mentions", "Mention in comment", "When someone mentions you in a comment"),
        Choice("notify_content_trending", "Content trending", "When your content starts trending"),
        Choice("notify_content_flagged", "Content flagged", "When your content is flagged for review"),
        Choice("notify_votes", "Vote milestones", "When your comments reach 10, 25, 50 votes and more"),
        Choice("notify_favorited_clip_comment", "Favorited clip comments", "Comments on a clip you favorited"),
    ),
    "Community" to listOf(
        Choice("notify_moderator_message", "Community moderator message", "Messages from community moderators"),
        Choice("notify_user_followed", "User followed me", "When another user follows you"),
        Choice("notify_comment_on_content", "Comment on my content", "When someone comments on your content"),
        Choice("notify_discussion_reply", "Reply to a discussion I'm in", "Replies where you're taking part"),
        Choice("notify_badges", "Badges and achievements", "When you earn a badge or achievement"),
        Choice("notify_rank_up", "Rank up", "When you reach a new rank"),
        Choice("notify_moderation", "Moderation actions", "Removed content, warnings and account actions"),
    ),
    "Creator notifications" to listOf(
        Choice("notify_clip_approved", "Clip approvals", "When your submitted clip is approved"),
        Choice("notify_clip_rejected", "Clip rejections", "When your submitted clip is rejected"),
        Choice("notify_clip_comments", "Comments on your clips", "When someone comments on a clip you made"),
        Choice("notify_clip_threshold", "Clip threshold alerts", "When your clips reach view or vote milestones"),
        Choice(
            "notify_streamer_digest", "Weekly streamer digest",
            "If you feature your clips: a Monday email with your top clips. Needs email notifications on.",
        ),
    ),
    "Creator live notifications" to listOf(
        Choice("notify_broadcaster_live", "Creator live on clpr", "When creators you follow go live"),
    ),
    "Global and marketing" to listOf(
        Choice("notify_marketing", "Marketing and product emails", "New features, tips and promotions"),
        Choice("notify_policy_updates", "Policy updates", "Changes to the terms and privacy policy"),
        Choice("notify_platform_announcements", "Platform announcements", "News about clpr"),
    ),
)

private val frequencies =
    listOf("immediate" to "Immediate", "daily" to "Daily digest", "weekly" to "Weekly digest", "never" to "Never")

/** Each change is saved at once. */
@Composable
fun PreferencesScreen(onBack: () -> Unit) = Screen("Preferences", onBack) { modifier ->
    val session = LocalSession.current
    val api = session.api
    val model = viewModel { LoadedModel { api.notificationPreferences() } }
    var asksToReset by remember { mutableStateOf(false) }
    var isResetting by remember { mutableStateOf(false) }

    fun save(name: String, value: JsonPrimitive) {
        val before = model.value ?: return
        val changed = JsonObject(before + (name to value))
        model.value = changed
        session.perform("change your notifications", "Couldn't save your preferences.") {
            try {
                api.updateNotificationPreferences(changed)
            } catch (error: ApiError) {
                model.value = before
                throw error
            }
        }
    }

    Loaded(model, "preferences", modifier) { preferences ->
        fun isOn(name: String) = (preferences[name] as? JsonPrimitive)?.booleanOrNull == true

        @Composable
        fun Toggle(choice: Choice, enabled: Boolean = true) {
            val isOn = isOn(choice.key)
            Row(
                Modifier.fillMaxWidth()
                    .toggleable(isOn, enabled, Role.Switch) { save(choice.key, JsonPrimitive(it)) }
                    .padding(16.dp, 12.dp),
                Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
            ) {
                Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp)) {
                    Text(choice.title, color = Theme.textPrimary, style = Theme.body)
                    Text(choice.detail, color = Theme.textSecondary, style = Theme.body)
                }
                Switch(isOn, onCheckedChange = null, enabled = enabled)
            }
        }

        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            SectionTitle("Master settings")
            Toggle(master)
            if (isOn(master.key)) {
                Frequency((preferences["email_digest"] as? JsonPrimitive)?.contentOrNull ?: "daily") {
                    save("email_digest", JsonPrimitive(it))
                }
            }
            Toggle(Choice("in_app_enabled", "In-app notifications", "Show notifications in clpr"))
            groups.forEach { (title, choices) ->
                SectionTitle(title)
                // The website doesn't let moderation notices be turned off.
                choices.forEach { Toggle(it, enabled = it.key != "notify_moderation") }
            }
            SecondaryButton("Reset to defaults", Modifier.padding(16.dp), enabled = !isResetting) { asksToReset = true }
        }
    }
    if (asksToReset) {
        ConfirmDialog("Reset all notification preferences?", null, "Reset", { asksToReset = false }) {
            session.perform("change your notifications", "Couldn't reset your preferences.") {
                isResetting = true
                try {
                    model.value = api.resetNotificationPreferences()
                    session.show("Preferences reset.")
                } finally {
                    isResetting = false
                }
            }
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(
        text, Modifier.padding(16.dp, 24.dp, 16.dp, 8.dp).semantics { heading() }, Theme.textSecondary,
        style = Theme.title,
    )
}

@Composable
private fun Frequency(chosen: String, onChoose: (String) -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().clickable(role = Role.DropdownList) { isOpen = true }.heightIn(min = 48.dp)
                .padding(16.dp, 12.dp),
            Arrangement.SpaceBetween,
        ) {
            Text("Email frequency", color = Theme.textPrimary, style = Theme.body)
            Text(frequencies.toMap()[chosen] ?: chosen, color = Theme.link, style = Theme.body)
        }
        DropdownMenu(isOpen, { isOpen = false }, containerColor = Theme.surface) {
            frequencies.forEach { (value, title) ->
                DropdownMenuItem(
                    text = { Text(title, style = Theme.body) },
                    onClick = { isOpen = false; onChoose(value) },
                )
            }
        }
    }
}
