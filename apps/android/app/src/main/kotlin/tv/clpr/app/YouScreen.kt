package tv.clpr.app

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp

@Composable
fun YouScreen(onOpen: (route: Any) -> Unit) = Screen("You") { modifier ->
    val session = LocalSession.current
    var asksToSignOut by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { session.refreshAccount() }
    Column(modifier.verticalScroll(rememberScrollState())) {
        val account = session.account
        if (account == null) {
            Invitation { session.prompt = Session.Prompt() }
        } else {
            Header(account) { onOpen(UserRoute(account.username)) }
        }
        HorizontalDivider(color = Theme.border)
        if (account != null) {
            LinkRow("Notifications", session.unread.takeIf { it > 0 }?.let { "$it unread" }) {
                onOpen(NotificationsRoute)
            }
            HorizontalDivider(color = Theme.border)
        }
        if (account?.hasCreatorTools == true) {
            LinkRow("Creator tools", "Manage clips and see how they're doing.") { onOpen(CreatorToolsRoute) }
            HorizontalDivider(color = Theme.border)
        }
        if (account?.canModerate == true) {
            LinkRow("Moderation", "Review queue, submissions and more.") { onOpen(ModerationRoute) }
            HorizontalDivider(color = Theme.border)
        }
        SubmissionRows(onOpen)
        SettingsRows(onOpen)
        HorizontalDivider(color = Theme.border)
        if (account != null) {
            LinkRow("Blocked users", null) { onOpen(BlockedRoute) }
            HorizontalDivider(color = Theme.border)
        }
        LinkRow("Help and privacy", "Contact us, and see what this app sends.") { onOpen(Help) }
        if (account != null) {
            HorizontalDivider(color = Theme.border)
            LinkRow("Sign out", null) { asksToSignOut = true }
        }
    }
    if (asksToSignOut) {
        ConfirmDialog("Sign out of clpr?", null, "Sign out", { asksToSignOut = false }) { session.signOut() }
    }
}

@Composable
private fun Header(account: Account, onOpen: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClickLabel = "Open your profile", role = Role.Button, onClick = onOpen)
            .padding(16.dp),
        Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
    ) {
        Avatar(account.avatarUrl, account.displayName, 64.dp)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(account.displayName, color = Theme.textPrimary, style = Theme.title)
            Text("@${account.username}", color = Theme.textTertiary, style = Theme.data)
            account.karmaPoints?.let {
                Text("${it.formatted} uppies", color = Theme.textTertiary, style = Theme.data)
            }
        }
    }
}

@Composable
private fun Invitation(onSignIn: () -> Unit) {
    Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
        Text("Sign in to vote, comment, and keep clips and playlists.", color = Theme.textSecondary, style = Theme.body)
        PrimaryButton("Sign in with Twitch", onClick = onSignIn)
    }
}
