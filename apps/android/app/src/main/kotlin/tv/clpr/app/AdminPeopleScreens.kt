package tv.clpr.app

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlin.time.Clock
import kotlin.time.Instant
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Another person's account as staff see it. */
@Serializable
data class AdminUser(
    val id: String,
    val username: String,
    val displayName: String,
    val email: String? = null,
    val avatarUrl: String? = null,
    val karmaPoints: Int = 0,
    /** "user", "moderator", "admin" or "service". */
    val role: String,
    val accountStatus: String? = null,
    val isBanned: Boolean = false,
    val commentSuspendedUntil: Instant? = null,
    val commentsRequireReview: Boolean? = null,
    val commentWarningCount: Int? = null,
    val createdAt: Instant,
    val lastLoginAt: Instant? = null,
) {
    val isSuspendedFromComments get() = commentSuspendedUntil?.let { it > Clock.System.now() } == true

    val status get() = when {
        isBanned -> "Banned"
        accountStatus == "unclaimed" -> "Unclaimed"
        else -> "Active"
    }

    /** Where a promotion or demotion leads, and the words for it. */
    val roleChange
        get() = when (role) {
            "user" -> "moderator" to "Promote to moderator"
            "moderator" -> "user" to "Demote to user"
            else -> null
        }
}

@Serializable
data class PeopleList(
    val users: List<AdminUser>? = null,
    val total: Int,
    val page: Int,
    val perPage: Int,
    val summary: Summary? = null,
) {
    @Serializable
    data class Summary(val signedInUsers: Int, val unclaimedCreators: Int, val staff: Int, val other: Int) {
        val line get() = "$signedInUsers signed in · $unclaimedCreators unclaimed creators · $staff staff · $other other"
    }

    val next get() = if (page * perPage < total) page + 1 else null
}

/** Another person's public account. */
@Serializable
class PublicProfile(val username: String)

suspend fun ApiClient.people(
    search: String = "", role: String? = null, status: String? = null, page: Int = 1, perPage: Int = 25,
): PeopleList {
    val query = listOfNotNull(
        "page" to "$page", "per_page" to "$perPage", if (search.isEmpty()) null else "search" to search,
        role?.let { "role" to it }, status?.let { "status" to it },
    )
    return get("admin/users", *query.toTypedArray())
}

suspend fun ApiClient.publicProfile(id: String): PublicProfile = get<Envelope<PublicProfile>>("users/$id").data

/** The admin API has no lookup by ID, so this searches for the username, which others' names may contain. */
suspend fun ApiClient.person(id: String, username: String): AdminUser {
    var page: Int? = 1
    while (page != null) {
        val found = people(search = username, page = page, perPage = 100)
        found.users?.firstOrNull { it.id == id }?.let { return it }
        page = found.next
    }
    throw ApiError.Server(404, null, null)
}

private suspend fun ApiClient.changePerson(
    id: String, change: String, method: Method = Method.POST, body: JsonObjectBuilder.() -> Unit = {},
) {
    text(method, "admin/users/$id/$change", buildJsonObject(body).takeIf { it.isNotEmpty() })
}

suspend fun ApiClient.setKarma(id: String, karma: Int) =
    changePerson(id, "karma", Method.PATCH) { put("karma_points", karma) }

suspend fun ApiClient.setRole(id: String, role: String) = changePerson(id, "role", Method.PATCH) { put("role", role) }

suspend fun ApiClient.ban(id: String, reason: String) = changePerson(id, "ban") { put("reason", reason) }

suspend fun ApiClient.unban(id: String) = changePerson(id, "unban")

/** [kind] is "warning", "temporary" or "permanent". Only a temporary one has a length. */
suspend fun ApiClient.suspendComments(id: String, kind: String, hours: Int?, reason: String) =
    changePerson(id, "suspend-comments") {
        put("suspension_type", kind)
        put("reason", reason)
        hours?.let { put("duration_hours", it) }
    }

suspend fun ApiClient.liftCommentSuspension(id: String, reason: String) =
    changePerson(id, "lift-comment-suspension") { put("reason", reason) }

suspend fun ApiClient.requireCommentReview(id: String, isRequired: Boolean, reason: String) =
    changePerson(id, "toggle-comment-review") {
        put("require_review", isRequired)
        put("reason", reason)
    }

private enum class RoleFilter { All, User, Moderator, Admin }

private enum class StatusFilter { All, Active, Banned, Unclaimed }

private data class PeopleFilter(
    val search: String = "", val role: RoleFilter = RoleFilter.All, val status: StatusFilter = StatusFilter.All,
)

@Composable
fun AdminPeopleScreen(nav: Navigator) = Screen("People", nav::back) { modifier ->
    val api = nav.api
    var text by rememberSaveable { mutableStateOf("") }
    val model = viewModel {
        ChoiceListModel(PeopleFilter(), AdminUser::id) { filter: PeopleFilter, page: Int? ->
            val found = api.people(
                filter.search,
                filter.role.takeIf { it != RoleFilter.All }?.name?.lowercase(),
                filter.status.takeIf { it != StatusFilter.All }?.name?.lowercase(),
                page ?: 1,
            )
            Page(found.users.orEmpty(), found.next)
        }
    }
    val totals = viewModel { LoadedModel { api.people(perPage = 1) } }
    ReloadAfterDecisions {
        model.list.reload()
        totals.reload(isQuiet = true)
    }
    val filter = model.choice
    Column(modifier.background(Theme.background)) {
        SearchBox(
            "Search by username or email", text,
            { text = it; if (it.isEmpty()) model.choose(model.choice.copy(search = "")) },
        ) { model.choose(model.choice.copy(search = text.trim())) }
        Column(Modifier.padding(horizontal = 16.dp)) {
            ChoiceRow("Role", RoleFilter.entries, filter.role, { it.name }) { model.choose(filter.copy(role = it)) }
            ChoiceRow("Status", StatusFilter.entries, filter.status, { it.name }) {
                model.choose(filter.copy(status = it))
            }
            totals.value?.summary?.let { Text(it.line, color = Theme.textSecondary, style = Theme.data) }
        }
        PagedList(model.list, ListCopy("people", "Nobody found", "Try another search or filter.")) { _, person ->
            val role = person.role.replaceFirstChar(Char::uppercase)
            LinkRow(person.displayName, "@${person.username} · $role · ${person.status}") { nav.openPerson(person) }
        }
    }
}

@Composable
fun PersonScreen(person: AdminUser, nav: Navigator) {
    val api = nav.api
    val model = viewModel { LoadedModel(person) { api.person(person.id, person.username) } }
    Person(model, nav)
}

/** Opens a person when all that is known is their ID, as in a report. */
@Composable
fun FoundPersonScreen(id: String, nav: Navigator) {
    val api = nav.api
    val model = viewModel { LoadedModel<AdminUser> { api.person(id, api.publicProfile(id).username) } }
    Person(model, nav)
}

private enum class PersonForm { Karma, Ban, Suspend, Lift, Review }

/** One person's facts and what can be done about their account. */
@Composable
private fun Person(model: LoadedModel<AdminUser>, nav: Navigator) =
    Screen(model.value?.displayName ?: "Person", nav::back) { modifier ->
        val session = LocalSession.current
        var confirmation by remember { mutableStateOf<Confirmation?>(null) }
        var form by rememberSaveable { mutableStateOf<PersonForm?>(null) }
        ReloadAfterDecisions { model.reload(isQuiet = true) }
        Loaded(model, "people", modifier) { user ->
            Column(
                Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                Arrangement.spacedBy(16.dp),
            ) {
                Row(
                    Modifier.semantics(mergeDescendants = true) {}, Arrangement.spacedBy(16.dp),
                    Alignment.CenterVertically,
                ) {
                    Avatar(user.avatarUrl, user.displayName, 64.dp)
                    Column {
                        Text(user.displayName, color = Theme.textPrimary, style = Theme.title)
                        Text("@${user.username}", color = Theme.textTertiary, style = Theme.data)
                    }
                }
                Facts(user)
                val refusal = when {
                    user.id == session.account?.id -> "You can't change your own account here."
                    user.role == "admin" -> "Nobody can change an administrator's account here."
                    else -> null
                }
                if (refusal != null) {
                    Text(refusal, color = Theme.textSecondary, style = Theme.body)
                } else {
                    SecondaryButton("Change karma") { form = PersonForm.Karma }
                    user.roleChange?.let { (role, title) ->
                        SecondaryButton(title) {
                            confirmation = Confirmation(
                                "$title?", "${user.displayName} will have the $role role.", title,
                                "Couldn't change the role.",
                            ) {
                                session.api.setRole(user.id, role)
                                session.show("${user.displayName} is now a $role.")
                            }
                        }
                    }
                    val isSuspended = user.isSuspendedFromComments
                    SecondaryButton(if (isSuspended) "Lift comment suspension" else "Suspend comments") {
                        form = if (isSuspended) PersonForm.Lift else PersonForm.Suspend
                    }
                    SecondaryButton(
                        if (user.commentsRequireReview == true) "Stop reviewing comments" else "Review comments first",
                    ) { form = PersonForm.Review }
                    if (user.isBanned) {
                        SecondaryButton("Unban") {
                            confirmation = Confirmation(
                                "Unban ${user.displayName}?", "They can sign in and take part again.", "Unban",
                                "Couldn't unban them.", isHarmful = false,
                            ) {
                                session.api.unban(user.id)
                                session.show("Unbanned ${user.displayName}.")
                            }
                        }
                    } else {
                        SecondaryButton("Ban") { form = PersonForm.Ban }
                    }
                }
                SecondaryButton("Audit log for ${user.displayName}") {
                    nav.open(AuditLogRoute(user.id, user.displayName))
                }
            }
            form?.let { PersonDialog(user, it) { form = null } }
        }
        Confirm(confirmation) { confirmation = null }
    }

@Composable
private fun Facts(user: AdminUser) {
    FactRow("Role", user.role.replaceFirstChar(Char::uppercase))
    FactRow("Status", user.status)
    FactRow("Karma", "${user.karmaPoints}")
    user.email?.let { FactRow("Email", it) }
    FactRow("Joined", dateAndTime(user.createdAt))
    user.lastLoginAt?.let { FactRow("Last signed in", dateAndTime(it)) }
    if (user.isSuspendedFromComments) {
        user.commentSuspendedUntil?.let { FactRow("Comments", "Suspended until ${dateAndTime(it)}") }
    }
    if (user.commentsRequireReview == true) FactRow("Comment review", "Required")
    user.commentWarningCount?.takeIf { it > 0 }?.let { FactRow("Warnings", "$it") }
}

@Composable
private fun PersonDialog(user: AdminUser, form: PersonForm, onDismiss: () -> Unit) {
    val session = LocalSession.current
    var text by rememberSaveable { mutableStateOf("") }
    var kind by rememberSaveable { mutableStateOf("temporary") }
    var hours by rememberSaveable { mutableStateOf("24") }
    val name = user.displayName
    val reviews = user.commentsRequireReview == true
    val reason = text.trim()
    val heading = when (form) {
        PersonForm.Karma -> "Change karma"
        PersonForm.Ban -> "Ban $name"
        PersonForm.Suspend -> "Suspend comments"
        PersonForm.Lift -> "Lift suspension"
        PersonForm.Review -> if (reviews) "Stop reviewing" else "Review comments"
    }
    val action = when (form) {
        PersonForm.Karma -> "Save"
        PersonForm.Ban -> "Ban"
        PersonForm.Suspend -> "Suspend"
        PersonForm.Lift -> "Lift"
        PersonForm.Review -> if (reviews) "Stop" else "Require"
    }
    val note = when (form) {
        PersonForm.Karma -> "Sets $name's karma. It is ${user.karmaPoints} now."
        PersonForm.Ban -> "$name can't sign in or take part until someone unbans them."
        PersonForm.Suspend -> when (kind) {
            "warning" -> "Records a warning on $name's account."
            "temporary" -> "$name can't comment for this long."
            else -> "$name can't comment."
        }
        PersonForm.Lift -> "$name can comment again."
        PersonForm.Review ->
            if (reviews) "$name's comments appear without waiting for a moderator."
            else "$name's comments wait for a moderator before others see them."
    }
    val isComplete = when (form) {
        PersonForm.Karma -> text.toIntOrNull()?.let { it in -1_000_000..1_000_000 } == true
        PersonForm.Ban, PersonForm.Review -> reason.length >= 3
        PersonForm.Suspend -> reason.length >= 10 && (kind != "temporary" || hours.toIntOrNull() in 1..8760)
        PersonForm.Lift -> reason.length >= 10
    }
    val numbers = KeyboardOptions(keyboardType = KeyboardType.Number)

    FormDialog(
        heading, action, "Couldn't update $name.", isComplete, onDismiss,
        onSave = {
            val api = session.api
            when (form) {
                PersonForm.Karma -> api.setKarma(user.id, text.toInt())
                PersonForm.Ban -> api.ban(user.id, reason)
                PersonForm.Suspend ->
                    api.suspendComments(user.id, kind, hours.toIntOrNull().takeIf { kind == "temporary" }, reason)
                PersonForm.Lift -> api.liftCommentSuspension(user.id, reason)
                PersonForm.Review -> api.requireCommentReview(user.id, !reviews, reason)
            }
            session.show("Saved $name's account.")
            session.moderationVersion++
        },
    ) {
        if (form == PersonForm.Suspend) {
            ChoiceRow(
                "Kind", listOf("warning", "temporary", "permanent"), kind, { it.replaceFirstChar(Char::uppercase) },
            ) { kind = it }
            if (kind == "temporary") FormField("Hours", hours, { hours = it }, limit = 4, keyboard = numbers)
        }
        if (form == PersonForm.Karma) {
            FormField("Karma", text, { text = it }, limit = 8, keyboard = numbers)
        } else {
            val needsTen = form == PersonForm.Lift || form == PersonForm.Suspend
            FormField(
                if (needsTen) "Reason (10 characters or more)" else "Reason", text, { text = it },
                limit = if (form == PersonForm.Lift) 500 else 1000, isLong = true,
            )
        }
        Text(note, color = Theme.textSecondary, style = Theme.body)
    }
}
