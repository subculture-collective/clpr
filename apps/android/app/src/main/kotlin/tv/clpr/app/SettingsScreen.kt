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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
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

private class SettingsData(val privacy: PrivacySettings, val countdowns: CountdownControls?)

@Composable
private fun SettingsScreen(api: ApiClient, onBack: () -> Unit, onOpen: (route: Any) -> Unit) =
    Screen("Settings", onBack) { modifier ->
        val session = LocalSession.current
        val scope = rememberCoroutineScope()
        var asksToSignOut by remember { mutableStateOf(false) }
        val model = viewModel {
            LoadedModel {
                // The rest of the settings still work without the countdown ones.
                val countdowns = try {
                    api.countdownControls()
                } catch (_: ApiError) {
                    null
                }
                SettingsData(api.privacySettings(), countdowns)
            }
        }

        /** Shows the change at once, and takes it back if it can't be saved. */
        fun change(to: PrivacySettings) {
            val data = model.value ?: return
            model.value = SettingsData(to, data.countdowns)
            session.perform("change your settings", "Couldn't save your settings.") {
                try {
                    api.save(to)
                } catch (error: ApiError) {
                    model.value = model.value?.let { SettingsData(data.privacy, it.countdowns) }
                    throw error
                }
            }
        }
        fun countdowns(request: suspend () -> CountdownControls) {
            session.perform("change your settings", "Couldn't save your settings.") {
                val found = request()
                model.value = model.value?.let { SettingsData(it.privacy, found) }
            }
        }

        Loaded(model, "settings", modifier) { data ->
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
                SectionTitle("Privacy")
                Privacy(data.privacy, ::change)
                HorizontalDivider(color = Theme.border)
                LinkRow("Your interests", "Topics and tags you want to see more of.") { onOpen(InterestsRoute) }
                HorizontalDivider(color = Theme.border)
                LinkRow("Two-step sign-in", "Ask for a code from your authenticator app.") { onOpen(TwoStepRoute) }
                HorizontalDivider(color = Theme.border)
                SectionTitle("Your clips in countdowns")
                if (data.countdowns == null) {
                    Paragraph("Your countdown settings couldn't be loaded. Pull down to try again.")
                } else {
                    Countdowns(
                        data.countdowns,
                        onExclude = { excluded -> countdowns { api.excludeFromCountdowns(excluded) } },
                        onStopFeaturing = { countdowns { api.stopFeaturing() } },
                    )
                }
                HorizontalDivider(color = Theme.border)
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
    SwitchRow("Show karma on your profile", privacy.showKarmaPublicly) { onChange(privacy.copy(showKarmaPublicly = it)) }
}

@Composable
private fun Countdowns(controls: CountdownControls, onExclude: (Boolean) -> Unit, onStopFeaturing: () -> Unit) {
    var asksToStop by remember { mutableStateOf(false) }
    Paragraph("clpr's daily countdowns and YouTube Shorts use public Twitch clips, each credited to its broadcaster.")
    val byStaff = controls.excluded && controls.exclusionSource == "admin"
    SwitchRow("Leave my clips out", controls.excluded, enabled = !byStaff, onChange = onExclude)
    Paragraph(
        if (byStaff) {
            "Your clips are left out at your request. Contact us to change this."
        } else {
            "Keeps your clips out of new countdowns. Clips already in YouTube videos are removed within 7 days."
        },
    )
    if (controls.featured) {
        Paragraph("Your clips are featured: clpr downloads them through Twitch's official clip download API.")
        SecondaryButton("Stop featuring my clips", Modifier.padding(16.dp, 8.dp)) { asksToStop = true }
    } else {
        Paragraph("To have clpr feature your clips, allow it on the website.")
        Column(Modifier.padding(16.dp, 8.dp)) { WebButton("Set up on clpr.tv", "https://clpr.tv/settings") }
    }
    if (asksToStop) {
        ConfirmDialog("Stop featuring your clips?", null, "Stop featuring", { asksToStop = false }, onStopFeaturing)
    }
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

@Composable
fun SectionTitle(text: String) = Text(
    text, Modifier.padding(16.dp, 16.dp, 16.dp, 8.dp).semantics { heading() }, Theme.textPrimary, style = Theme.title,
)

@Composable
private fun Paragraph(text: String) =
    Text(text, Modifier.padding(16.dp, 4.dp), Theme.textSecondary, style = Theme.body)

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
