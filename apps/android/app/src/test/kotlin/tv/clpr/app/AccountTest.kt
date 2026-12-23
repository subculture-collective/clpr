package tv.clpr.app

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Signing in, keeping the session fresh, and ending it. */
class AccountTest {
    private val renewed = """{"access_token": "new-access", "refresh_token": "new-refresh"}"""

    @Test
    fun refreshesOnceBeforeTheTokenExpires() = runBlocking {
        val api = StubApi(listOf(Stub("POST auth/refresh", 200, renewed), Stub(null, 200, VIEWER_JSON)))
        val credentials = Credentials(MemoryStore(SavedSession("old-access", "old-refresh", 0, viewer)))
        val refresh: suspend (String) -> Tokens = { token ->
            assertEquals("old-refresh", token)
            json.decodeFromString<Tokens>(renewed).also { api.sent += "refresh" }
        }
        val tokens = List(5) { async(Dispatchers.Default) { credentials.accessToken(refresh) } }.awaitAll()
        assertEquals(List(5) { "new-access" }, tokens)
        assertEquals(listOf("refresh"), api.sent)
        assertEquals("new-refresh", credentials.session?.refreshToken)
        assertEquals(viewer, credentials.session?.account)
    }

    @Test
    fun retriesOnceWhenTheServerRefusesTheToken() = runBlocking {
        val api = StubApi(
            listOf(
                Stub("GET auth/me", 401, "{}"), Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("POST auth/refresh", 200, renewed),
            ),
            viewer,
        )
        assertEquals("viewer", api.client.account().username)
        assertEquals(
            listOf("GET auth/me", "POST auth/refresh {\"refresh_token\":\"refresh\"}", "GET auth/me"), api.sent,
        )
        assertEquals(listOf("Bearer access", null, "Bearer new-access"), api.tokens)
    }

    @Test
    fun endsTheSessionOnlyWhenTheServerSaysSo() {
        fun credentials() = Credentials(MemoryStore(SavedSession("old", "refresh", 0, viewer)))
        val busy = credentials()
        assertEquals("old", runBlocking { busy.accessToken { throw ApiError.Server(503, null) } })
        assertEquals("refresh", busy.session?.refreshToken)
        val revoked = credentials()
        assertThrows(ApiError.SignedOut::class.java) {
            runBlocking { revoked.accessToken { throw ApiError.Server(401, null) } }
        }
        assertNull(revoked.session)
    }

    @Test
    fun aRefreshCannotReviveAFinishedSession() {
        val credentials = Credentials(MemoryStore(SavedSession("old", "refresh", 0, viewer)))
        assertThrows(ApiError.SignedOut::class.java) {
            runBlocking {
                credentials.accessToken {
                    credentials.end()
                    Tokens("new", "new", 900)
                }
            }
        }
        assertNull(credentials.session)
    }

    @Test
    fun reportsThatARequestNeedsAnAccount() {
        assertThrows(ApiError.SignedOut::class.java) { runBlocking { StubApi(401 to "{}").client.account() } }
    }

    @Test
    fun continuesAfterSigningIn() = runBlocking {
        val session = Session(StubApi(200 to VIEWER_JSON).client, CoroutineScope(Dispatchers.Unconfined))
        var done = 0
        session.perform("save this clip", "Couldn't save the clip.") { done++ }
        assertEquals("save this clip", session.prompt?.purpose)
        assertEquals(0, done)
        session.signIn(Tokens("a", "r", 900))
        assertEquals(1, done)
        assertNull(session.prompt)
        session.perform("save this clip", "Couldn't save the clip.") { throw ApiError.Offline }
        assertEquals("Couldn't save the clip. Check your connection and try again.", session.notice?.text)
    }

    @Test
    fun forgetsTokensWhenTheAccountCannotBeRead() {
        val session = Session(StubApi(500 to "{}").client, CoroutineScope(Dispatchers.Unconfined))
        assertThrows(ApiError.Server::class.java) { runBlocking { session.signIn(Tokens("a", "r", 900)) } }
        assertFalse(session.isSignedIn)
        assertNull(session.api.credentials.session)
    }

    @Test
    fun readsBothSignInAnswers() {
        assertEquals("example-refresh", json.decodeFromString<SignInAnswer>(fixture("auth-session")).tokens?.refreshToken)
        val challenge = json.decodeFromString<SignInAnswer>(fixture("auth-mfa-required"))
        assertTrue(challenge.mfaRequired)
        assertEquals("example-challenge", challenge.mfaChallenge)
    }

    @Test
    fun buildsTheSignInAddress() {
        // The example from RFC 7636.
        val attempt = TwitchSignIn("state", "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        assertEquals(
            "https://clpr.test/api/v1/auth/twitch?client=android&state=state" +
                "&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256",
            attempt.url(StubApi().client.baseUrl),
        )
        assertEquals(43, TwitchSignIn().verifier.length)
        assertTrue(TwitchSignIn().state != TwitchSignIn().state)
    }

    @Test
    fun checksWhereTheCodeCameFrom() {
        val attempt = TwitchSignIn("right", "verifier")
        assertEquals(TwitchSignIn.Result.Code("abc"), attempt.read("https://clpr.tv/app/signed-in?code=abc&state=right"))
        assertEquals(TwitchSignIn.Result.Failed, attempt.read("https://clpr.tv/app/signed-in?code=abc&state=wrong"))
        assertEquals(TwitchSignIn.Result.Failed, attempt.read("https://clpr.test/app/signed-in?code=abc&state=right"))
        assertEquals(TwitchSignIn.Result.Failed, attempt.read("https://clpr.tv/app/signed-in?state=right"))
        assertEquals(TwitchSignIn.Result.Denied, attempt.read("https://clpr.tv/app/signed-in?error=access_denied&state=right"))
    }
}
