package tv.clpr.app

import androidx.compose.runtime.Composable

/**
 * Turns following or bookmarking on and off. It shows the new state at once through [show],
 * and goes back if [change] fails. [titles] are what the button says while off and while on,
 * and [actions] complete "Sign in to …" and "Couldn't …": "follow xQc" and "unfollow xQc".
 */
@Composable
fun ToggleButton(
    isOn: Boolean,
    titles: Pair<String, String>,
    actions: Pair<String, String>,
    show: (Boolean) -> Unit,
    change: suspend (Boolean) -> Unit,
) {
    val session = LocalSession.current
    val toggle = {
        val target = !isOn
        val action = if (target) actions.first else actions.second
        session.perform(action, "Couldn't $action.") {
            show(target)
            try {
                change(target)
            } catch (error: ApiError) {
                show(!target)
                throw error
            }
        }
    }
    if (isOn) SecondaryButton(titles.second, onClick = toggle) else PrimaryButton(titles.first, onClick = toggle)
}

@Composable
fun FollowButton(name: String, isFollowing: Boolean, show: (Boolean) -> Unit, change: suspend (Boolean) -> Unit) =
    ToggleButton(isFollowing, "Follow" to "Unfollow", "follow $name" to "unfollow $name", show, change)
