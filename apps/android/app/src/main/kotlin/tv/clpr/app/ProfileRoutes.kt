package tv.clpr.app

import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlinx.serialization.Serializable

@Serializable
data class UserRoute(val username: String)

@Serializable
data class ProfileListRoute(val userId: String, val list: ProfileList)

@Serializable
data object NotificationsRoute

@Serializable
data object PreferencesRoute

/** The screens for profiles and notifications. */
fun NavGraphBuilder.peopleScreens(nav: Navigator) {
    composable<UserRoute> { entry ->
        ProfileScreen(entry.toRoute<UserRoute>().username, nav::back) { id, list -> nav.open(ProfileListRoute(id, list)) }
    }
    composable<ProfileListRoute> { entry ->
        val route = entry.toRoute<ProfileListRoute>()
        ProfileListScreen(route.userId, route.list, nav)
    }
    composable<NotificationsRoute> { NotificationsScreen(nav) { nav.open(PreferencesRoute) } }
    composable<PreferencesRoute> { PreferencesScreen(nav::back) }
}
