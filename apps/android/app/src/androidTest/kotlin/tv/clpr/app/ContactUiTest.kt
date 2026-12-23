package tv.clpr.app

import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.isNotEnabled
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import org.junit.Assert.assertEquals
import org.junit.Test

class ContactUiTest : UiTest() {
    @Test
    fun sendsAMessage() {
        val api = launch(
            listOf(
                Stub(null, 200, fixture("clips-populated")),
                Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("POST contact", 201, "{}"),
            ),
            viewer,
        )
        write("The app is good, thank you.")
        rule.onNode(hasText("viewer@example.com")).assertExists()
        shot("contact form")
        checkAccessibility()
        rule.onNode(hasText("Send message")).performScrollTo()
        tap(hasText("Send message"))
        waitFor(hasText("Message sent. We'll answer by email."))
        assertEquals(
            """POST contact {"email":"viewer@example.com","category":"account","subject":"A test",""" +
                """"message":"The app is good, thank you."}""",
            api.sent.last(),
        )
        shot("help")
        checkAccessibility()
    }

    /** Skipped unless it runs against the disposable backend, which takes three messages an hour. */
    @Test
    fun sendsAMessageSignedOutLive() {
        launchLive(username = null)
        write("Written by a test.")
        waitFor(hasText("Send message") and isNotEnabled())
        type("Your email address", "someone@example.com")
        waitFor(hasText("Send message") and isEnabled())
        rule.onNode(hasText("Send message")).performScrollTo()
        tap(hasText("Send message"))
        waitFor(hasText("Message sent. We'll answer by email."))
    }

    private fun write(message: String) {
        openTab("You")
        tap(hasContentDescription("Help and privacy", substring = true))
        tap(hasText("Write to us"))
        tap(hasText("What is it about?"))
        tap(hasText("Account help"))
        type("Subject", "A test")
        type("Message (at least 10 characters)", message)
    }

    private fun type(field: String, text: String) {
        val box = hasSetTextAction() and hasText(field)
        waitFor(box)
        rule.onNode(box).performScrollTo().performTextInput(text)
    }
}
