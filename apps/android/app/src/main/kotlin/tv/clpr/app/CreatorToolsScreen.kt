package tv.clpr.app

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlinx.serialization.Serializable

@Serializable
data object CreatorToolsRoute

@Serializable
data class DashboardRoute(val creatorId: String)

@Serializable
data class AnalyticsRoute(val creatorName: String)

@Serializable
data object MyCountdownsRoute

@Serializable
data class ClipRoomRoute(val channel: String)

val Account.isStaff get() = role == "admin" || role == "moderator"

/** The Twitch account that this person's clips are credited to. */
val Account.creatorId get() = twitchId?.takeUnless { it.isEmpty() }

val Account.hasCreatorTools get() = creatorId != null || isStaff

/** Whether the dashboard of [creator] is open to this account. */
fun Account.manages(creator: String) = creatorId == creator || isStaff

/** The screens behind "Creator tools". */
fun NavGraphBuilder.creatorScreens(nav: Navigator) {
    composable<CreatorToolsRoute> { CreatorToolsScreen(nav) }
    composable<DashboardRoute> { DashboardScreen(it.toRoute<DashboardRoute>().creatorId, nav) }
    composable<MyCountdownsRoute> { Screen("Countdowns", nav::back) { Box(it) { MyCountdowns(nav) } } }
    composable<AnalyticsRoute> { AnalyticsScreen(it.toRoute<AnalyticsRoute>().creatorName, nav) }
    composable<ClipRoomRoute> { ClipRoomScreen(it.toRoute<ClipRoomRoute>().channel, nav) }
    composable<WebhooksRoute> { WebhooksScreen(nav) }
    composable<WebhookRoute> { WebhookScreen(it.toRoute<WebhookRoute>().id, nav) }
}

/** On a creator's page, the way into their dashboard for those who may use it. */
@Composable
fun ManageButton(creatorId: String, nav: Navigator) {
    if (LocalSession.current.account?.manages(creatorId) != true) return
    TextButton({ nav.open(DashboardRoute(creatorId)) }) { Text("Manage", color = Theme.link, style = Theme.title) }
}

@Composable
private fun CreatorToolsScreen(nav: Navigator) = Screen("Creator tools", nav::back) { modifier ->
    val account = LocalSession.current.account
    Column(modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
        val creatorId = account?.creatorId
        if (creatorId != null) {
            LinkRow("Creator dashboard", "Your clips, countdown results, clip packs and analytics.") {
                nav.open(DashboardRoute(creatorId))
            }
            HorizontalDivider(color = Theme.border)
            LinkRow("Clip room", "Watch the clips your chat posts.") { nav.open(ClipRoomRoute(account.username)) }
            HorizontalDivider(color = Theme.border)
        } else {
            Text(
                "To manage a creator's clips, open their page and tap Manage.", Modifier.padding(16.dp),
                Theme.textSecondary, style = Theme.body,
            )
            HorizontalDivider(color = Theme.border)
        }
        LinkRow("Webhooks", "For developers: hear from clpr when clips change.") { nav.open(WebhooksRoute) }
        HorizontalDivider(color = Theme.border)
    }
}
