package tv.clpr.app

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** The signed-in person's own account. */
@Serializable
data class Account(
    val id: String,
    val username: String,
    val displayName: String,
    val avatarUrl: String?,
    val bio: String?,
    val karmaPoints: Int?,
    /** "user", "moderator" or "admin". */
    val role: String,
    val accountType: String?,
    val email: String?,
    val twitchId: String? = null,
)

/** The tokens that sign-in and refresh return. A refresh leaves out [expiresIn], which is in seconds. */
@Serializable
class Tokens(val accessToken: String, val refreshToken: String, val expiresIn: Long?)

/** Signing in either finishes or asks for a second step. */
@Serializable
class SignInAnswer(
    val mfaRequired: Boolean = false,
    val mfaChallenge: String?,
    val accessToken: String?,
    val refreshToken: String?,
    val expiresIn: Long?,
) {
    val tokens get() = if (accessToken != null && refreshToken != null) Tokens(accessToken, refreshToken, expiresIn) else null
}

suspend fun ApiClient.account(): Account = get("auth/me")

suspend fun ApiClient.finishSignIn(attempt: TwitchSignIn, code: String): SignInAnswer =
    sendAnonymously(
        "auth/twitch/callback",
        buildJsonObject {
            put("code", code)
            put("state", attempt.state)
            put("code_verifier", attempt.verifier)
        },
    )

/** Checks a code from an authenticator app, or a backup code. */
suspend fun ApiClient.verifyCode(code: String, challenge: String): Tokens =
    sendAnonymously(
        "auth/mfa/verify-login",
        buildJsonObject {
            put("code", code)
            put("mfa_challenge", challenge)
        },
    )

/** Ends a session on the server. The app has already forgotten it. */
suspend fun ApiClient.endSession(refreshToken: String) {
    sendAnonymously<JsonObject>("auth/logout", buildJsonObject { put("refresh_token", refreshToken) })
}

/** Only development servers have this. */
suspend fun ApiClient.signInAsTestAccount(username: String): Tokens =
    sendAnonymously("auth/test-login", buildJsonObject { put("username", username) })
