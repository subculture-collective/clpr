package tv.clpr.app

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable

@Serializable
data object SettingsRoute

@Serializable
data object TwoStepRoute

@Serializable
data object StatisticsRoute

@Serializable
data object InterestsRoute

@Serializable
data object DeleteAccountRoute

fun NavGraphBuilder.settingsScreens(nav: Navigator) {
    val api = nav.api
    composable<SettingsRoute> { SettingsScreen(api, nav::back, nav::open) }
    composable<TwoStepRoute> { TwoStepScreen(api, nav::back) }
    composable<StatisticsRoute> { StatisticsScreen(api, nav::back) }
    composable<InterestsRoute> {
        Screen("Your interests", nav::back) { InterestsChooser(api, isFirstTime = false, it, onDone = nav::back) }
    }
    composable<DeleteAccountRoute> { DeleteAccountScreen(nav::back) }
}

/** The rows of the You tab for someone's own numbers and settings. */
@Composable
fun SettingsRows(onOpen: (route: Any) -> Unit) {
    if (!LocalSession.current.isSignedIn) return
    HorizontalDivider(color = Theme.border)
    LinkRow("Your statistics", "Activity, reputation and badges.") { onOpen(StatisticsRoute) }
    HorizontalDivider(color = Theme.border)
    LinkRow("Settings", "Privacy, two-step sign-in and your account.") { onOpen(SettingsRoute) }
}

@Composable
private fun SettingsScreen(api: ApiClient, onBack: () -> Unit, onOpen: (route: Any) -> Unit) =
    Screen("Settings", onBack) { modifier ->
        val session = LocalSession.current
        val scope = rememberCoroutineScope()
        var asksToSignOut by remember { mutableStateOf(false) }
        val model = viewModel { LoadedModel { api.privacySettings() } }

        /** Shows the change at once, and takes it back if it can't be saved. */
        fun change(to: PrivacySettings) {
            val before = model.value ?: return
            model.value = to
            session.perform("change your settings", "Couldn't save your settings.") {
                try {
                    api.save(to)
                } catch (error: ApiError) {
                    // A later change has been sent with everything it shows.
                    if (model.value == to) model.value = before
                    throw error
                }
            }
        }

        Loaded(model, "settings", modifier) { settings ->
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
                SectionTitle("Privacy")
                Privacy(settings, ::change)
                HorizontalDivider(color = Theme.border)
                LinkRow("Your interests", "Topics and tags you want to see more of.") { onOpen(InterestsRoute) }
                HorizontalDivider(color = Theme.border)
                LinkRow("Two-step sign-in", "Ask for a code from your authenticator app.") { onOpen(TwoStepRoute) }
                HorizontalDivider(color = Theme.border)
                // The API finds someone's clips by their Twitch account.
                if (session.account?.creatorId != null) {
                    LinkRow("Your clips in countdowns", "Leave them out, or see where they placed.") {
                        onOpen(MyCountdownsRoute)
                    }
                    HorizontalDivider(color = Theme.border)
                }
                LinkRow("Sign out everywhere", "End every session, including this one.") { asksToSignOut = true }
                HorizontalDivider(color = Theme.border)
                LinkRow("Delete account", "And how to get a copy of your data.") { onOpen(DeleteAccountRoute) }
            }
        }
        if (asksToSignOut) {
            ConfirmDialog(
                "Sign out everywhere?",
                "You'll be signed out in every browser and app, including this one. " +
                    "It can take up to 15 minutes to reach every device.",
                "Sign out", { asksToSignOut = false },
            ) {
                scope.launch {
                    try {
                        session.signOutEverywhere()
                    } catch (error: ApiError) {
                        session.show(error, "Couldn't sign you out everywhere.")
                    }
                }
            }
        }
    }

@Composable
private fun Privacy(privacy: PrivacySettings, onChange: (PrivacySettings) -> Unit) {
    Text("Who can see your profile", Modifier.padding(16.dp, 4.dp), Theme.textSecondary, style = Theme.body)
    Column(Modifier.selectableGroup()) {
        listOf("public" to "Everyone", "followers" to "Followers only", "private" to "Only you").forEach { (value, name) ->
            val selected = privacy.profileVisibility == value
            Row(
                Modifier.fillMaxWidth().heightIn(min = 48.dp)
                    .selectable(selected, role = Role.RadioButton) { onChange(privacy.copy(profileVisibility = value)) }
                    .padding(horizontal = 16.dp),
                Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
            ) {
                RadioButton(selected, onClick = null)
                Text(name, color = Theme.textPrimary, style = Theme.body)
            }
        }
    }
    SwitchRow("Show uppies on your profile", privacy.showKarmaPublicly) { onChange(privacy.copy(showKarmaPublicly = it)) }
}

@Composable
private fun SwitchRow(title: String, isOn: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp)
            .toggleable(isOn, enabled, Role.Switch, onValueChange = onChange).padding(16.dp, 8.dp),
        Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
    ) {
        Text(title, Modifier.weight(1f), Theme.textPrimary, style = Theme.body)
        Switch(isOn, onCheckedChange = null, enabled = enabled)
    }
}

/** Deleting an account and exporting data are switched off on the website, which gives this address. */
@Composable
private fun DeleteAccountScreen(onBack: () -> Unit) = Screen("Delete account", onBack) { modifier ->
    val session = LocalSession.current
    val uriHandler = LocalUriHandler.current
    Column(
        modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
        Arrangement.spacedBy(12.dp),
    ) {
        Text(
            "To delete your account or get a copy of your data, email $PRIVACY_EMAIL from the address on your " +
                "Twitch account.",
            color = Theme.textPrimary, style = Theme.body,
        )
        PrimaryButton("Email a deletion request") {
            try {
                uriHandler.openUri("mailto:$PRIVACY_EMAIL?subject=Delete%20my%20account")
            } catch (_: IllegalArgumentException) {
                session.show("There's no email app here. Write to $PRIVACY_EMAIL.", isProblem = true)
            }
        }
    }
}

private const val PRIVACY_EMAIL = "privacy@clpr.tv"
