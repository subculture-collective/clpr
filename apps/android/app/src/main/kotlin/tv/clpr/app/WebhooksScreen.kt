package tv.clpr.app

import android.content.ClipData
import android.content.ClipboardManager
import android.os.PersistableBundle
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlin.time.Instant
import kotlin.time.toJavaInstant
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.add
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray

@Serializable
data object WebhooksRoute

@Serializable
data class WebhookRoute(val id: String)

@Serializable
data class Webhook(
    val id: String,
    val url: String,
    val events: List<String>,
    val isActive: Boolean,
    val description: String? = null,
    val createdAt: Instant,
    val lastDeliveryAt: Instant? = null,
    val targetType: String? = null,
) {
    val isDiscord get() = targetType == "discord"

    val summary get() = listOfNotNull(
        if (isActive) "Active" else "Paused", "Discord".takeIf { isDiscord }, events.joinToString(", "),
    ).joinToString(" · ")
}

@Serializable
data class WebhookDelivery(
    val id: String,
    val eventType: String,
    val status: String,
    val httpStatusCode: Int? = null,
    val errorMessage: String? = null,
    val attemptCount: Int,
    val maxAttempts: Int,
    val createdAt: Instant,
)

/** The events that can be sent, and the ones a Discord channel can take. */
@Serializable
data class WebhookEvents(val data: List<String>, val meta: Meta? = null) {
    @Serializable
    data class Meta(val discordEvents: List<String>? = null)

    fun choices(forDiscord: Boolean) = if (forDiscord) meta?.discordEvents.orEmpty() else data
}

/** A new webhook. The secret that signs its requests comes this once. */
@Serializable
class NewWebhook(val secret: String? = null)

@Serializable
private class WebhookSecret(val secret: String)

/** Why the API turned a webhook down, when it says so. */
val ApiError.webhookRefusal: String?
    get() = when {
        this is ApiError.RateLimited -> "Too many tries for now. Try again in an hour."
        this is ApiError.Server && status == 400 -> message
        else -> null
    }

suspend fun ApiClient.webhooks(): List<Webhook> = get<ListEnvelope<Webhook>>("webhooks").data.orEmpty()

suspend fun ApiClient.webhook(id: String): Webhook = get<Envelope<Webhook>>("webhooks/$id").data

suspend fun ApiClient.webhookEvents(): WebhookEvents = get("webhooks/events")

suspend fun ApiClient.createWebhook(change: JsonObject): NewWebhook = send(Method.POST, "webhooks", change)

/** A field that is left out of [change] stays as it is. */
suspend fun ApiClient.changeWebhook(id: String, change: JsonObject) {
    text(Method.PATCH, "webhooks/$id", change)
}

suspend fun ApiClient.deleteWebhook(id: String) {
    text(Method.DELETE, "webhooks/$id")
}

suspend fun ApiClient.newWebhookSecret(id: String): String =
    send<WebhookSecret>(Method.POST, "webhooks/$id/regenerate-secret").secret

suspend fun ApiClient.deliveries(id: String, page: Int): Page<WebhookDelivery, Int> {
    // Not a ListEnvelope: its meta counts pages and has no has_next.
    val found = get<Envelope<List<WebhookDelivery>?>>("webhooks/$id/deliveries", "page" to "$page", "limit" to "20")
    return Page(found.data.orEmpty(), if (found.data?.size == 20) page + 1 else null)
}

/** Keeps a secret while the screen turns, and nowhere that outlives the app. */
class SecretModel : ViewModel() {
    var secret by mutableStateOf<String?>(null)
}

private fun Instant.shown() = DateTimeFormatter.ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
    .withZone(ZoneId.systemDefault()).format(toJavaInstant())

@Composable
fun WebhooksScreen(nav: Navigator) {
    val api = nav.api
    val model = viewModel {
        LoadedModel {
            coroutineScope {
                val events = async { api.webhookEvents() }
                api.webhooks() to events.await()
            }
        }
    }
    val made = viewModel { SecretModel() }
    var isAdding by rememberSaveable { mutableStateOf(false) }
    // One may have changed on the screen that this one comes back from.
    LaunchedEffect(Unit) { if (model.value != null) model.reload(isQuiet = true) }

    Screen("Webhooks", nav::back, actions = {
        if (model.value != null) ActionButton("Add webhook", R.drawable.ic_add) { isAdding = true }
    }) { modifier ->
        Loaded(model, "webhooks", modifier) { (webhooks) ->
            LazyColumn {
                item {
                    Column(Modifier.padding(16.dp), Arrangement.spacedBy(8.dp)) {
                        Note("For developers: clpr calls your server, or posts to a Discord channel, when something happens to clips.")
                        if (webhooks.isEmpty()) Note("No webhooks yet.")
                    }
                }
                items(webhooks, { it.id }) {
                    HorizontalDivider(color = Theme.border)
                    LinkRow(it.url, it.summary) { nav.open(WebhookRoute(it.id)) }
                }
            }
        }
    }
    val events = model.value?.second
    if (isAdding && events != null) {
        WebhookForm(events, null, { isAdding = false }) { change, isDiscord ->
            val secret = api.createWebhook(change).secret
            made.secret = secret.takeUnless { isDiscord }
            model.reload(isQuiet = true)
        }
    }
    made.secret?.let { SecretDialog(it) { made.secret = null } }
}

@Composable
fun WebhookScreen(id: String, nav: Navigator) {
    val session = LocalSession.current
    val api = nav.api
    val model = viewModel {
        LoadedModel {
            coroutineScope {
                val events = async { api.webhookEvents() }
                api.webhook(id) to events.await()
            }
        }
    }
    val deliveries = viewModel { PagedListModel(WebhookDelivery::id) { page: Int? -> api.deliveries(id, page ?: 1) } }
    val made = viewModel { SecretModel() }
    var isEditing by rememberSaveable { mutableStateOf(false) }
    var asksToDelete by rememberSaveable { mutableStateOf(false) }
    var asksForSecret by rememberSaveable { mutableStateOf(false) }
    val found = model.value

    Screen("Webhook", nav::back, actions = {
        if (found != null) TextButton({ isEditing = true }) { Text("Edit", color = Theme.link, style = Theme.title) }
    }) { modifier ->
        if (found == null) {
            Loaded(model, "webhook details", modifier) {}
            return@Screen
        }
        val webhook = found.first
        PagedList(
            deliveries, ListCopy("deliveries", "No deliveries yet", "They show up here once something happens."), modifier,
            header = {
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                    SelectionContainer { Text(webhook.url, color = Theme.textPrimary, style = Theme.title) }
                    webhook.description?.takeIf { it.isNotEmpty() }?.let {
                        Text(it, color = Theme.textPrimary, style = Theme.body)
                    }
                    Note(webhook.events.joinToString(", "))
                    Note(
                        listOfNotNull(
                            "Created ${webhook.createdAt.shown()}",
                            webhook.lastDeliveryAt?.let { "last delivery ${it.shown()}" },
                        ).joinToString(" · "),
                    )
                    SwitchRow("Active", "clpr sends events while this is on.", webhook.isActive) { isActive ->
                        model.value = webhook.copy(isActive = isActive) to found.second
                        session.send {
                            try {
                                api.changeWebhook(id, buildJsonObject { put("is_active", isActive) })
                            } catch (error: ApiError) {
                                model.value = webhook to found.second
                                session.show(error, "Couldn't update the webhook.")
                            }
                        }
                    }
                    if (!webhook.isDiscord) SecondaryButton("New secret") { asksForSecret = true }
                    SecondaryButton("Delete webhook") { asksToDelete = true }
                    FormHeading("Deliveries")
                }
            },
        ) { _, delivery -> DeliveryRow(delivery) }
    }

    if (isEditing && found != null) {
        WebhookForm(found.second, found.first, { isEditing = false }) { change, _ ->
            api.changeWebhook(id, change)
            model.reload(isQuiet = true)
        }
    }
    if (asksForSecret) {
        ConfirmDialog("Make a new secret?", "The old one stops working right away.", "Make a new secret", { asksForSecret = false }) {
            session.send {
                try {
                    made.secret = api.newWebhookSecret(id)
                } catch (error: ApiError) {
                    error.webhookRefusal?.let { session.show(it, isProblem = true) }
                        ?: session.show(error, "Couldn't make a new secret.")
                }
            }
        }
    }
    if (asksToDelete) {
        ConfirmDialog("Delete this webhook?", "You can't undo this.", "Delete webhook", { asksToDelete = false }) {
            val leave = nav.closer()
            session.send {
                try {
                    api.deleteWebhook(id)
                    leave()
                } catch (error: ApiError) {
                    session.show(error, "Couldn't delete the webhook.")
                }
            }
        }
    }
    made.secret?.let { SecretDialog(it) { made.secret = null } }
}

@Composable
private fun DeliveryRow(delivery: WebhookDelivery) {
    Column(
        Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(16.dp), Arrangement.spacedBy(4.dp),
    ) {
        Text(
            "${delivery.eventType} · ${delivery.status.replaceFirstChar(Char::uppercase)}",
            color = if (delivery.status == "failed") Theme.warning else Theme.textPrimary, style = Theme.title,
        )
        Note(
            listOfNotNull(
                delivery.createdAt.shown(), delivery.httpStatusCode?.let { "HTTP $it" },
                "attempt ${delivery.attemptCount} of ${delivery.maxAttempts}",
            ).joinToString(" · "),
        )
        delivery.errorMessage?.takeIf { it.isNotEmpty() }?.let { Note(it) }
    }
}

/** Makes a webhook, or changes [webhook]. */
@Composable
private fun WebhookForm(
    events: WebhookEvents,
    webhook: Webhook?,
    onDismiss: () -> Unit,
    onSave: suspend (change: JsonObject, isDiscord: Boolean) -> Unit,
) {
    var isDiscord by rememberSaveable { mutableStateOf(webhook?.isDiscord == true) }
    var url by rememberSaveable { mutableStateOf(webhook?.url.orEmpty()) }
    var description by rememberSaveable { mutableStateOf(webhook?.description.orEmpty()) }
    var chosen by rememberSaveable { mutableStateOf(webhook?.events.orEmpty()) }
    val choices = events.choices(isDiscord)
    val picked = choices.filter { it in chosen }
    FormDialog(
        heading = if (webhook == null) "New webhook" else "Edit webhook",
        action = if (webhook == null) "Create" else "Save",
        failure = if (webhook == null) "Couldn't create the webhook." else "Couldn't save the webhook.",
        isComplete = url.isNotBlank() && picked.isNotEmpty(),
        onDismiss = onDismiss,
        onSave = {
            onSave(
                buildJsonObject {
                    put("url", url.trim())
                    putJsonArray("events") { picked.forEach { add(it) } }
                    put("description", description.trim())
                    if (webhook == null) put("target_type", if (isDiscord) "discord" else "generic")
                },
                isDiscord,
            )
        },
        explain = { it.webhookRefusal },
    ) {
        if (webhook == null) {
            ChoiceRow(
                "Destination", listOf(false, true), isDiscord,
                { if (it) "Discord channel" else "Your endpoint (signed JSON)" },
            ) { isDiscord = it }
        }
        FormField(
            if (isDiscord) "Discord webhook URL" else "Webhook URL", url, { url = it }, 2048,
            keyboard = KeyboardOptions(keyboardType = KeyboardType.Uri),
        )
        if (isDiscord) Note("In Discord: channel settings, Integrations, Webhooks, Copy Webhook URL.")
        FormField("Description (optional)", description, { description = it }, 500, isLong = true)
        FormHeading("Events")
        choices.forEach { event ->
            val isOn = event in chosen
            Row(
                Modifier.fillMaxWidth().toggleable(isOn, role = Role.Checkbox) {
                    chosen = if (it) chosen + event else chosen - event
                }.heightIn(min = 48.dp),
                Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
            ) {
                Checkbox(isOn, onCheckedChange = null)
                Text(event, color = Theme.textPrimary, style = Theme.body)
            }
        }
    }
}

/** The secret that signs a webhook's requests. It can't be read again, so only a button closes this. */
@Composable
private fun SecretDialog(secret: String, onDone: () -> Unit) {
    val context = LocalContext.current
    var isCopied by rememberSaveable { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = {},
        properties = DialogProperties(dismissOnBackPress = false, dismissOnClickOutside = false),
        confirmButton = { TextButton(onDone) { Text("I've saved it", color = Theme.link, style = Theme.title) } },
        dismissButton = {
            TextButton({
                val clip = ClipData.newPlainText("Webhook secret", secret)
                // Keeps the preview of what was copied from showing it.
                clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
                context.getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
                isCopied = true
            }) { Text(if (isCopied) "Copied" else "Copy secret", color = Theme.link, style = Theme.title) }
        },
        title = { Text("Webhook secret", style = Theme.title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Copy this secret now. It won't be shown again.", style = Theme.body)
                SelectionContainer { Text(secret, style = Theme.body.copy(fontFamily = FontFamily.Monospace)) }
            }
        },
        shape = RectangleShape,
        containerColor = Theme.surface,
    )
}
