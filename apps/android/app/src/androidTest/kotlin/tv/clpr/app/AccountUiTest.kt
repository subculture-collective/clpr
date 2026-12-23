package tv.clpr.app

import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AccountUiTest : UiTest() {
    @Test
    fun invitesPeopleToSignIn() {
        launch(200 to fixture("clips-populated"))
        openTab("You")
        waitFor(hasText("Sign in with Twitch"))
        checkAccessibility()
        shot("signed out")
        tap(hasText("Sign in with Twitch"))
        waitFor(hasText("Continue with Twitch"))
        checkAccessibility()
        shot("sign in")
        tap(hasContentDescription("Back"))
        rule.waitUntilDoesNotExist(hasText("Continue with Twitch"))
    }

    /** Also covers a sign-in that comes back after Android closed the app. */
    @Test
    fun finishesASignInThatNeedsACode() {
        val api = StubApi(
            listOf(
                Stub(null, 200, fixture("clips-populated")),
                Stub("POST auth/twitch/callback", 200, fixture("auth-mfa-required")),
                Stub("POST auth/mfa/verify-login", 401, """{"error": "Invalid code"}"""),
                Stub("POST auth/mfa/verify-login", 200, fixture("auth-session")),
                Stub("GET auth/me", 200, VIEWER_JSON),
            ),
        )
        val session = Session(api.client)
        val saved = androidx.lifecycle.SavedStateHandle(mapOf("state" to "expected", "verifier" to "secret"))
        val model = SignInModel(session, saved)
        rule.setContent { Theme { session.prompt?.let { SignInDialog(model, it.purpose) } } }
        rule.runOnUiThread { model.finish("https://clpr.tv/app/signed-in?code=abc&state=expected") }
        val field = hasSetTextAction()
        waitFor(field)
        rule.onNode(field).performTextInput("000000")
        rule.onNode(field).performImeAction()
        waitFor(hasText("That code isn't right. Check it and try again."))
        checkAccessibility()
        shot("wrong code")
        rule.onNode(field).performImeAction()
        rule.waitUntil(10_000) { session.isSignedIn }
        rule.waitUntilDoesNotExist(field)
        assertEquals(
            "POST auth/twitch/callback {\"code\":\"abc\",\"state\":\"expected\",\"code_verifier\":\"secret\"}",
            api.sent.first(),
        )
    }

    @Test
    fun showsTheAccountAndSignsOut() {
        val api = launch(
            listOf(
                Stub(null, 200, fixture("clips-populated")), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("POST auth/logout", 200, "{}"),
            ),
            viewer,
        )
        openTab("You")
        waitFor(hasText("Fixture viewer"))
        checkAccessibility()
        shot("signed in")
        tap(hasContentDescription("Sign out"))
        waitFor(hasText("Sign out of clpr?"))
        shot("sign out")
        tap(hasText("Sign out"))
        rule.waitUntil(10_000) { "POST auth/logout {\"refresh_token\":\"refresh\"}" in api.sent }
        openTab("You")
        waitFor(hasText("Sign in with Twitch"))
    }

    @Test
    fun saysWhenTheSessionEnds() {
        launch(
            listOf(
                Stub(null, 200, fixture("clips-populated")), Stub("GET auth/me", 401, "{}"),
                Stub("POST auth/refresh", 401, "{}"),
            ),
            viewer,
        )
        waitFor(hasText("Your session ended. Sign in again to continue."))
        waitFor(hasContentDescription("Number 1, Native contract fixture", substring = true))
        shot("session ended")
    }

    @Test
    fun keepsTheSessionEncrypted() {
        val context = androidx.test.platform.app.InstrumentationRegistry.getInstrumentation().targetContext
        val store = KeystoreStore(context)
        val session = SavedSession("access-secret", "refresh-secret", 5, viewer)
        store.save(session)
        assertEquals(session, KeystoreStore(context).load())
        assertFalse("secret" in java.io.File(context.noBackupFilesDir, "session").readBytes().decodeToString())
        store.save(null)
        assertTrue(store.load() == null)
    }

    @Test
    fun signsInLive() {
        launchLive()
        openTab("You")
        waitFor(hasText("@mobile-viewer"))
        shot("live account")
    }
}
