package tv.clpr.app

import android.content.Intent
import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.launch

/** Someone's profile, or the signed-in person's own. */
@Composable
fun ProfileScreen(username: String, onBack: () -> Unit, onList: (String, ProfileList) -> Unit) {
    val session = LocalSession.current
    val api = session.api
    // Signing in changes what the profile says about you and them.
    val model = viewModel(key = "profile ${session.account?.id}") { LoadedModel { api.profile(username) } }
    val profile = model.value
    val isOwn = profile != null && profile.id == session.account?.id
    var isBlocked by remember { mutableStateOf(false) }
    var reports by rememberSaveable { mutableStateOf(false) }
    var isEditing by rememberSaveable { mutableStateOf(false) }
    var asksToBlock by remember { mutableStateOf(false) }

    fun block() = profile?.let {
        session.perform("block someone", "Couldn't block ${it.displayName}.") {
            api.block(it.id)
            isBlocked = true
            model.value = model.value?.following(false)
        }
    }

    fun unblock() = profile?.let {
        session.perform("manage blocked users", "Couldn't unblock ${it.displayName}.") {
            api.unblock(it.id)
            isBlocked = false
        }
    }

    Screen(
        "@$username", onBack,
        actions = {
            if (profile != null) {
                ProfileMenu(
                    profile, isOwn, isBlocked,
                    onReport = { session.perform("report someone", "Couldn't open the report.") { reports = true } },
                    onBlock = { session.perform("block someone", "Couldn't block them.") { asksToBlock = true } },
                    onUnblock = { unblock() },
                )
            }
        },
    ) { modifier ->
        // A profile that is private or gone answers the same way.
        Loaded(model, "profiles", modifier) { found ->
            var reputation by remember { mutableStateOf<Reputation?>(null) }
            var karma by remember { mutableStateOf<KarmaBreakdown?>(null) }
            LaunchedEffect(found.id) {
                // Badges, the karma split and the block are extra; the profile is complete without them.
                launch { orNull { api.reputation(found.id) }?.let { reputation = it } }
                if (isOwn) {
                    launch { orNull { api.karma(found.id) }?.let { karma = it } }
                } else if (session.isSignedIn) {
                    launch {
                        orNull { api.blockedUsers(0, limit = 100) }?.let { blocked ->
                            isBlocked = blocked.items.any { it.id == found.id }
                        }
                    }
                }
            }
            Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
                Header(found, reputation?.rank, karma) {
                    when {
                        isOwn -> SecondaryButton("Edit profile") { isEditing = true }
                        isBlocked -> {
                            Text("You blocked ${found.displayName}.", color = Theme.textSecondary, style = Theme.body)
                            SecondaryButton("Unblock") { unblock() }
                        }
                        else -> FollowButton(found, model)
                    }
                }
                HorizontalDivider(color = Theme.border)
                val lists = listOfNotNull(
                    ProfileList.Clips to "${found.stats.clipsSubmitted.formatted} submitted",
                    ProfileList.Comments to null,
                    ProfileList.Activity to null,
                    ProfileList.Followers to found.followerCount.people,
                    ProfileList.Following to found.followingCount.people,
                    (ProfileList.Upvoted to null).takeIf { isOwn },
                    (ProfileList.Downvoted to null).takeIf { isOwn },
                )
                lists.forEach { (list, detail) ->
                    LinkRow(list.title, detail) { onList(found.id, list) }
                    HorizontalDivider(color = Theme.border)
                }
                if (isOwn) reputation?.let { Scores(it) }
                reputation?.badges?.takeIf { it.isNotEmpty() }?.let { Badges(it) }
            }
        }
    }

    if (profile != null) {
        if (reports) ReportDialog(ReportTarget(ReportTarget.Kind.User, profile.id)) { reports = false }
        if (isEditing) EditProfileDialog(profile, onSaved = model::reload) { isEditing = false }
        if (asksToBlock) {
            ConfirmDialog(
                "Block ${profile.displayName}?",
                "Their comments are hidden from you, and you stop following each other.", "Block",
                { asksToBlock = false },
            ) { block() }
        }
    }
}

@Composable
private fun FollowButton(profile: Profile, model: LoadedModel<Profile>) {
    val session = LocalSession.current
    var isChanging by remember { mutableStateOf(false) }
    val follows = !profile.isFollowing

    fun toggle() {
        val failure = "Couldn't ${if (follows) "follow" else "unfollow"} ${profile.displayName}."
        session.perform("follow people", failure) {
            isChanging = true
            model.value = model.value?.following(follows)
            try {
                if (follows) session.api.follow(profile.id) else session.api.unfollow(profile.id)
            } catch (error: ApiError) {
                model.value = model.value?.following(!follows)
                throw error
            } finally {
                isChanging = false
            }
        }
    }

    if (profile.isFollowing) {
        SecondaryButton("Unfollow", enabled = !isChanging, onClick = ::toggle)
    } else {
        PrimaryButton("Follow", enabled = !isChanging, onClick = ::toggle)
    }
}

@Composable
private fun Header(profile: Profile, rank: String?, karma: KarmaBreakdown?, actions: @Composable () -> Unit) {
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    Column(Modifier.fillMaxWidth().padding(16.dp), Arrangement.spacedBy(12.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Avatar(profile.avatarUrl, profile.displayName, 80.dp)
            Text(profile.displayName, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
            Text("@${profile.username}", color = Theme.textTertiary, style = Theme.data)
            rank?.let { Text(it, color = Theme.link, style = Theme.data) }
        }
        profile.bio?.takeIf { it.isNotEmpty() }?.let { Text(it, color = Theme.textPrimary, style = Theme.body) }
        if (profile.isBanned) Text("This user is banned", color = Theme.warning, style = Theme.body)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            val joined = DateUtils.formatDateTime(
                context, profile.createdAt.toEpochMilliseconds(),
                DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_YEAR or DateUtils.FORMAT_ABBREV_MONTH,
            )
            listOfNotNull(
                "${profile.karmaPoints.formatted} uppies",
                karma?.let { "${it.clipKarma.formatted} from clips · ${it.commentKarma.formatted} from comments" },
                "Joined $joined",
            ).forEach { Text(it, color = Theme.textSecondary, style = Theme.data) }
        }
        profile.links.listed.forEach { link ->
            val text = "${link.name}: ${link.value}"
            val url = link.url
            if (url == null) {
                Text(text, color = Theme.textSecondary, style = Theme.body)
            } else {
                Text(
                    text,
                    Modifier.fillMaxWidth().clickable(role = Role.Button) { uriHandler.openUri(url) }
                        .heightIn(min = 48.dp).wrapContentHeight(),
                    Theme.link, style = Theme.body,
                )
            }
        }
        actions()
    }
}

/** How the site scores you. Only shown to you. */
@Composable
private fun Scores(reputation: Reputation) {
    Column(Modifier.padding(16.dp), Arrangement.spacedBy(4.dp)) {
        Text("Reputation", Modifier.padding(bottom = 8.dp).semantics { heading() }, Theme.textSecondary, style = Theme.title)
        listOfNotNull(
            "Trust score: ${reputation.trustScore.formatted}",
            "Engagement: ${reputation.engagementScore.formatted}",
            reputation.stats?.let { "Comments: ${it.totalComments.formatted}" },
            reputation.stats?.let { "Votes: ${it.totalVotesCast.formatted}" },
            reputation.stats?.let { "Submissions: ${it.totalClipsSubmitted.formatted}" },
        ).forEach { Text(it, color = Theme.textPrimary, style = Theme.body) }
    }
    HorizontalDivider(color = Theme.border)
}

@Composable
private fun Badges(badges: List<Reputation.Badge>) {
    Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
        Text("Badges", Modifier.semantics { heading() }, Theme.textSecondary, style = Theme.title)
        badges.forEach {
            Column(Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(4.dp)) {
                Text(it.name, color = Theme.textPrimary, style = Theme.title)
                Text(it.description, color = Theme.textSecondary, style = Theme.body)
            }
        }
    }
}

@Composable
private fun ProfileMenu(
    profile: Profile,
    isOwn: Boolean,
    isBlocked: Boolean,
    onReport: () -> Unit,
    onBlock: () -> Unit,
    onUnblock: () -> Unit,
) {
    val context = LocalContext.current
    OverflowMenu("More") { close ->
        MenuItem("Share") {
            close()
            val send = Intent(Intent.ACTION_SEND).setType("text/plain")
                .putExtra(Intent.EXTRA_TEXT, Website.user(profile.username))
            context.startActivity(Intent.createChooser(send, null))
        }
        if (!isOwn) {
            MenuItem("Report") { close(); onReport() }
            MenuItem(if (isBlocked) "Unblock ${profile.displayName}" else "Block ${profile.displayName}") {
                close()
                if (isBlocked) onUnblock() else onBlock()
            }
        }
    }
}
