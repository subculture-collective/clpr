package tv.clpr.app

import android.icu.text.NumberFormat
import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Instant

val Int.formatted: String get() = NumberFormat.getInstance().format(this)
val Int.people: String get() = if (this == 1) "1 person" else "$formatted people"

/** Like "2 days ago". */
val Instant.ago: String get() = DateUtils.getRelativeTimeSpanString(toEpochMilliseconds()).toString()

/** One of the lists a profile opens. */
@Composable
fun ProfileListScreen(userId: String, list: ProfileList, nav: Navigator) = Screen(list.title, nav::back) { modifier ->
    val api = nav.api
    when (list) {
        ProfileList.Clips, ProfileList.Upvoted, ProfileList.Downvoted -> {
            val model = viewModel { PagedListModel(Clip::id) { page: Int? -> api.clips(userId, list, page ?: 1) } }
            val copy = when (list) {
                ProfileList.Upvoted -> ListCopy("clips", "No upvoted clips", "Clips you upvote show up here.")
                ProfileList.Downvoted -> ListCopy("clips", "No downvoted clips", "Clips you downvote show up here.")
                else -> ListCopy("clips", "No clips submitted yet", "Clips they submit show up here.")
            }
            ClipList(model, copy, modifier, nav::openClip)
        }
        ProfileList.Comments -> PagedList(
            viewModel { PagedListModel(UserComment::id) { page: Int? -> api.comments(userId, page ?: 1) } },
            ListCopy("comments", "No comments yet", "Their comments show up here."),
            modifier,
        ) { _, comment -> UserCommentRow(comment) { nav.open(ClipRoute(comment.clipId)) } }
        ProfileList.Activity -> PagedList(
            viewModel { PagedListModel(ActivityItem::id) { page: Int? -> api.activity(userId, page ?: 1) } },
            ListCopy("activity", "No recent activity", "What they do shows up here."),
            modifier,
        ) { _, item ->
            val route = item.clipId?.let(::ClipRoute) ?: item.targetUser?.let(::UserRoute)
            ActivityRow(item, route?.let { { nav.open(it) } })
        }
        ProfileList.Followers, ProfileList.Following -> PagedList(
            viewModel { PagedListModel(Person::id) { page: Int? -> api.people(userId, list, page ?: 1) } },
            if (list == ProfileList.Followers) {
                ListCopy("people", "No followers yet", "People who follow them show up here.")
            } else {
                ListCopy("people", "Not following anyone yet", "People they follow show up here.")
            },
            modifier,
        ) { _, person ->
            Row(
                Modifier.fillMaxWidth().clickable(role = Role.Button) { nav.open(UserRoute(person.username)) }
                    .padding(16.dp),
            ) { PersonSummary(person) }
        }
    }
}

/** Who someone is. The row around it says what tapping does. */
@Composable
fun PersonSummary(person: Person, modifier: Modifier = Modifier) {
    Row(modifier, Arrangement.spacedBy(12.dp)) {
        Avatar(person.avatarUrl, person.displayName)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(person.displayName, color = Theme.textPrimary, style = Theme.title)
            Text("@${person.username}", color = Theme.textTertiary, style = Theme.data)
            person.bio?.takeIf { it.isNotEmpty() }?.let {
                Text(it, color = Theme.textSecondary, style = Theme.body, maxLines = 3, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun UserCommentRow(comment: UserComment, onClick: () -> Unit) {
    Column(
        Modifier.fillMaxWidth().clickable(role = Role.Button, onClick = onClick).padding(16.dp),
        Arrangement.spacedBy(8.dp),
    ) {
        Text(comment.content, color = Theme.textPrimary, style = Theme.body, maxLines = 6, overflow = TextOverflow.Ellipsis)
        Text("${comment.voteScore} points · ${comment.createdAt.ago}", color = Theme.textTertiary, style = Theme.data)
        Text("View on clip", color = Theme.link, style = Theme.title)
    }
}

/** Some things, like following a creator, have nothing to open. */
@Composable
private fun ActivityRow(item: ActivityItem, onClick: (() -> Unit)?) {
    val clickable = onClick?.let { Modifier.clickable(role = Role.Button, onClick = it) }
        ?: Modifier.semantics(mergeDescendants = true) {}
    Column(Modifier.fillMaxWidth().then(clickable).padding(16.dp), Arrangement.spacedBy(4.dp)) {
        Text(item.sentence, color = Theme.textPrimary, style = Theme.body)
        item.clipTitle?.let { Text(it, color = Theme.link, style = Theme.title) }
        Text(item.createdAt.ago, color = Theme.textTertiary, style = Theme.data)
    }
}
