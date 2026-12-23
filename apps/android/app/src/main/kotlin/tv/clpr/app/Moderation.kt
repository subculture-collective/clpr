package tv.clpr.app

import android.text.format.DateUtils
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.navigation.NavGraphBuilder
import androidx.navigation.compose.composable
import androidx.navigation.toRoute
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString

val Account.isAdmin get() = role == "admin"
val Account.canModerate get() = isAdmin || role == "moderator"

@Serializable data object ModerationRoute
@Serializable data object ReviewQueueRoute
@Serializable data object ReviewCommentsRoute
@Serializable data object ReportsRoute
@Serializable data class ReportRoute(val id: String)
@Serializable data object ModeratedClipsRoute
@Serializable data object PendingSubmissionsRoute
/** The API has no way to load one submission, so the screen gets all of it. */
@Serializable data class PendingSubmissionRoute(val submission: String)
@Serializable data object ModeratorsRoute
@Serializable data class AuditLogRoute(val aboutId: String? = null, val aboutName: String? = null)
@Serializable data object AdminPeopleRoute
@Serializable data class PersonRoute(val person: String)
@Serializable data class FoundPersonRoute(val id: String)
@Serializable data object PlatformAnalyticsRoute
@Serializable data object CollectionsAdminRoute
@Serializable data class CollectionAdminRoute(val id: String, val name: String)
@Serializable data object CountdownsAdminRoute
@Serializable data object TopicsAdminRoute
@Serializable data class TopicAdminRoute(val id: String, val name: String, val slug: String)
@Serializable data object TagsAdminRoute
@Serializable data object TagPromotionRoute
@Serializable data object AutomationRoute
@Serializable data class ScriptRoute(val id: String)
@Serializable data object SyncRoute
@Serializable data object WebhookFailuresRoute

/** The screens behind the Moderation row on the You tab. */
fun NavGraphBuilder.moderationScreens(nav: Navigator) {
    composable<ModerationRoute> { ModerationScreen(nav) }
    composable<ReviewQueueRoute> { ReviewQueueScreen(null, nav) }
    composable<ReviewCommentsRoute> { ReviewQueueScreen(FlaggedType.Comment, nav) }
    composable<ReportsRoute> { ReportsScreen(nav) }
    composable<ReportRoute> { ReportScreen(it.toRoute<ReportRoute>().id, nav) }
    composable<ModeratedClipsRoute> { ModeratedClipsScreen(nav) }
    composable<PendingSubmissionsRoute> { PendingSubmissionsScreen(nav) }
    composable<PendingSubmissionRoute> { entry ->
        val submission = remember { json.decodeFromString<PendingSubmission>(entry.toRoute<PendingSubmissionRoute>().submission) }
        PendingSubmissionScreen(submission, nav::back)
    }
    composable<ModeratorsRoute> { ModeratorsScreen(nav::back) }
    composable<AuditLogRoute> { AuditLogScreen(it.toRoute<AuditLogRoute>(), nav::back) }
    composable<AdminPeopleRoute> { AdminPeopleScreen(nav) }
    composable<PersonRoute> { entry ->
        val person = remember { json.decodeFromString<AdminUser>(entry.toRoute<PersonRoute>().person) }
        PersonScreen(person, nav)
    }
    composable<FoundPersonRoute> { FoundPersonScreen(it.toRoute<FoundPersonRoute>().id, nav) }
    composable<PlatformAnalyticsRoute> { PlatformAnalyticsScreen(nav.api, nav::back) }
    composable<CollectionsAdminRoute> { CollectionsAdminScreen(nav) }
    composable<CollectionAdminRoute> { CollectionAdminScreen(it.toRoute<CollectionAdminRoute>(), nav) }
    composable<CountdownsAdminRoute> { CountdownsAdminScreen(nav) }
    composable<TopicsAdminRoute> { TopicsAdminScreen(nav) }
    composable<TopicAdminRoute> { TopicAdminScreen(it.toRoute<TopicAdminRoute>(), nav) }
    composable<TagsAdminRoute> { TagsAdminScreen(nav) }
    composable<TagPromotionRoute> { TagPromotionScreen(nav) }
    composable<AutomationRoute> { SmartPlaylistsScreen(nav, ScriptOwner.Platform) }
    composable<ScriptRoute> { SmartPlaylistScreen(it.toRoute<ScriptRoute>().id, nav, ScriptOwner.Platform) }
    composable<SyncRoute> { SyncScreen(nav::back) }
    composable<WebhookFailuresRoute> { WebhookFailuresScreen(nav.api, nav::back) }
}

fun Navigator.openSubmission(submission: PendingSubmission) = open(PendingSubmissionRoute(json.encodeToString(submission)))
fun Navigator.openPerson(person: AdminUser) = open(PersonRoute(json.encodeToString(person)))

/** How much is waiting beside each section. */
data class WaitingCounts(
    val queue: Int = 0,
    val reports: Int = 0,
    val submissions: Int = 0,
    val removals: Int = 0,
    val promotions: Int = 0,
    val webhooks: Int = 0,
)

/** A count that can't be loaded is left out. */
suspend fun ApiClient.waitingCounts(isAdmin: Boolean): WaitingCounts {
    suspend fun count(load: suspend () -> Int) = try {
        load()
    } catch (_: ApiError) {
        0
    }
    return WaitingCounts(
        count { reviewStats().totalPending },
        count { if (isAdmin) reports("pending", null, 1, limit = 1).meta.total else 0 },
        count { pendingSubmissions(1, limit = 1).meta.total },
        count { if (isAdmin) countdownRemovals().size else 0 },
        count { if (isAdmin) tagPromotionCount() else 0 },
        count { if (isAdmin) webhookFailureCount() else 0 },
    )
}

@Composable
private fun ModerationScreen(nav: Navigator) = Screen("Moderation", nav::back) { modifier ->
    val account = LocalSession.current.account
    val version = LocalSession.current.moderationVersion
    var waiting by remember { mutableStateOf(WaitingCounts()) }
    LaunchedEffect(version, account?.role) {
        if (account?.canModerate == true) waiting = nav.api.waitingCounts(account.isAdmin)
    }
    Column(modifier.fillMaxWidth().verticalScroll(rememberScrollState())) {
        if (account?.canModerate != true) {
            Text(
                "This account can't use moderation tools.", Modifier.padding(16.dp), Theme.textSecondary,
                style = Theme.body,
            )
            return@Column
        }
        @Composable
        fun Section(route: Any, title: String, detail: String, count: Int = 0) {
            LinkRow(title, if (count > 0) "$count waiting" else detail) { nav.open(route) }
            HorizontalDivider(color = Theme.border)
        }
        if (account.isAdmin) {
            GroupHeading("Overview")
            Section(PlatformAnalyticsRoute, "Platform analytics", "Audience and platform health")
        }
        GroupHeading("Moderation")
        Section(ReviewQueueRoute, "Review queue", "Prioritized moderation work", waiting.queue)
        if (account.isAdmin) Section(ReportsRoute, "Reports", "User-submitted reports", waiting.reports)
        Section(ModeratedClipsRoute, "Clips", "Review and manage clips")
        Section(ReviewCommentsRoute, "Comments", "Review community replies")
        Section(PendingSubmissionsRoute, "Submissions", "Approve community submissions", waiting.submissions)
        if (account.isAdmin) Section(ModeratorsRoute, "Moderators", "Roles and permissions")
        Section(AuditLogRoute(), "Audit logs", "Administrative activity")
        GroupHeading("Discovery")
        Section(CollectionsAdminRoute, "Curated collections", "Featured clip collections")
        if (account.isAdmin) {
            Section(AutomationRoute, "Playlist automation", "Rules for generated collections")
            Section(CountdownsAdminRoute, "Countdowns", "Exclusions and video takedowns", waiting.removals)
        }
        Section(TopicsAdminRoute, "Topics", "Editorial topic taxonomy")
        if (account.isAdmin) {
            Section(TagsAdminRoute, "Tags", "Tag cleanup and blacklist")
            Section(TagPromotionRoute, "Tag promotion", "Review emerging tags", waiting.promotions)
        }
        GroupHeading("Operations")
        if (account.isAdmin) Section(AdminPeopleRoute, "People", "Signed-in users, imported creators and staff")
        Section(SyncRoute, "Sync controls", "Twitch ingestion controls")
        if (account.isAdmin) {
            Section(WebhookFailuresRoute, "Webhook failures", "Replay failed deliveries", waiting.webhooks)
            val uriHandler = LocalUriHandler.current
            LinkRow("API reference", "Opens clpr.tv in your browser") {
                uriHandler.openUri("https://clpr.tv/admin/api-docs")
            }
        }
    }
}

@Composable
private fun GroupHeading(text: String) {
    Text(
        text, Modifier.padding(16.dp, 24.dp, 16.dp, 8.dp).semantics { heading() }, Theme.textSecondary,
        style = Theme.title,
    )
}

/** Something to ask about before doing it. [failure] is like "Couldn't ban them." */
class Confirmation(
    val title: String,
    val message: String,
    val button: String,
    val failure: String,
    val isHarmful: Boolean = true,
    val action: suspend () -> Unit,
)

@Composable
fun Confirm(confirmation: Confirmation?, onDismiss: () -> Unit) {
    if (confirmation == null) return
    val session = LocalSession.current
    ConfirmDialog(confirmation.title, confirmation.message, confirmation.button, onDismiss, confirmation.isHarmful) {
        session.decide(confirmation.failure, confirmation.action)
    }
}

/** What the server says is wrong with what was sent. */
val ApiError.complaint get() = (this as? ApiError.Server)?.takeIf { it.status == 400 || it.status == 409 }?.message

/** Runs a decision that another moderator may have made first, then lets the lists load again. */
fun Session.decide(failure: String, action: suspend () -> Unit) = perform("moderate", failure) {
    try {
        action()
    } catch (error: ApiError) {
        show(staleMessage(error) ?: throw error, isProblem = true)
        return@perform
    }
    moderationVersion++
}

/** What to say when another moderator got there first. */
fun Session.staleMessage(error: ApiError): String? {
    if (error !is ApiError.Server || (error.status != 404 && error.status != 409)) return null
    moderationVersion++
    return error.message
}

/** Calls [reload] when a decision has been made since this screen last showed its list. */
@Composable
fun ReloadAfterDecisions(reload: () -> Unit) {
    val version = LocalSession.current.moderationVersion
    var seen by rememberSaveable { mutableIntStateOf(version) }
    LaunchedEffect(version) {
        if (version == seen) return@LaunchedEffect
        seen = version
        reload()
    }
}

/** A name and what belongs to it. */
@Composable
fun FactRow(name: String, value: String) {
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.spacedBy(2.dp)) {
        Text(name, color = Theme.textTertiary, style = Theme.data)
        Text(value, color = Theme.textPrimary, style = Theme.body)
    }
}

@Composable
fun SearchBox(label: String, text: String, onChange: (String) -> Unit, onSearch: () -> Unit) {
    val focus = LocalFocusManager.current
    OutlinedTextField(
        text, onChange, Modifier.fillMaxWidth().padding(16.dp, 8.dp), textStyle = Theme.body,
        label = { Text(label, style = Theme.body) },
        trailingIcon = {
            if (text.isNotEmpty()) {
                IconButton({ onChange("") }) { Icon(painterResource(R.drawable.ic_clear), "Clear search") }
            }
        },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions { focus.clearFocus(); onSearch() },
        singleLine = true, shape = RectangleShape,
    )
}

/** The paging that the admin lists use. */
@Serializable
class PageCount(val page: Int, val total: Int, val totalPages: Int)

/** The API sends null for an empty list. */
@Serializable
class AdminList<T>(val data: List<T>?, val meta: PageCount) {
    fun page(): Page<T, Int> = Page(data.orEmpty(), if (meta.page < meta.totalPages) meta.page + 1 else null)
}

@Composable
fun dateAndTime(time: Instant): String = DateUtils.formatDateTime(
    LocalContext.current, time.toEpochMilliseconds(),
    DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_SHOW_TIME or DateUtils.FORMAT_ABBREV_MONTH,
)
