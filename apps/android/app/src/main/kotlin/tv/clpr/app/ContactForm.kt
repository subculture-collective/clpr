package tv.clpr.app

import androidx.annotation.Keep
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.input.KeyboardType
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

@Keep
enum class ContactTopic(val title: String) {
    Feedback("Feedback"), Account("Account help"), Billing("Billing"), Abuse("Abuse")
}

/** Works without an account too. */
@Composable
fun ContactForm(onDismiss: () -> Unit) {
    val session = LocalSession.current
    var topic by rememberSaveable { mutableStateOf(ContactTopic.Feedback) }
    var email by rememberSaveable { mutableStateOf(session.account?.email.orEmpty()) }
    var subject by rememberSaveable { mutableStateOf("") }
    var message by rememberSaveable { mutableStateOf("") }

    FormDialog(
        "Write to us", "Send message", "Couldn't send the message.",
        // The API's own limits.
        isComplete = '@' in email && subject.trim().length >= 3 && message.trim().length >= 10,
        onDismiss,
        onSave = {
            session.api.contact(topic, email.trim(), subject.trim(), message.trim())
            session.show("Message sent. We'll answer by email.")
        },
        explain = { if (it is ApiError.Server && it.status == 400) "Check your email address." else null },
    ) {
        ChoiceRow("What is it about?", ContactTopic.entries, topic, ContactTopic::title) { topic = it }
        FormField(
            "Your email address", email, { email = it }, limit = 255,
            keyboard = KeyboardOptions(keyboardType = KeyboardType.Email),
        )
        FormField("Subject", subject, { subject = it }, limit = 200)
        FormField("Message (at least 10 characters)", message, { message = it }, limit = 5_000, isLong = true)
        Text(
            "We use your email address only to answer you. To ask for a copy of your data or to delete your account, " +
                "write to privacy@clpr.tv.",
            color = Theme.textSecondary, style = Theme.body,
        )
    }
}

suspend fun ApiClient.contact(topic: ContactTopic, email: String, subject: String, message: String) {
    text(
        Method.POST, "contact",
        buildJsonObject {
            put("email", email)
            put("category", topic.name.lowercase())
            put("subject", subject)
            put("message", message)
        },
    )
}
