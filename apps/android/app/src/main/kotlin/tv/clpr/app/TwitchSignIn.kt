package tv.clpr.app

import java.security.MessageDigest
import java.security.SecureRandom
import kotlin.io.encoding.Base64
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * One try at signing in with Twitch; docs/product/native-sign-in.md describes the steps.
 * [verifier] proves to the API that this app started it, and never leaves in an address.
 */
class TwitchSignIn(val state: String = random(), val verifier: String = random()) {
    val challenge get() = encode(MessageDigest.getInstance("SHA-256").digest(verifier.toByteArray()))

    fun url(baseUrl: HttpUrl): String = baseUrl.newBuilder().addPathSegments("auth/twitch")
        .addQueryParameter("client", "android")
        .addQueryParameter("state", state)
        .addQueryParameter("code_challenge", challenge)
        .addQueryParameter("code_challenge_method", "S256")
        .build().toString()

    sealed interface Result {
        data class Code(val code: String) : Result

        /** They told Twitch no. */
        data object Denied : Result
        data object Failed : Result
    }

    fun read(callback: String): Result {
        val url = callback.toHttpUrlOrNull() ?: return Result.Failed
        val code = url.queryParameter("code")
        return when {
            !isCallback(callback) || url.queryParameter("state") != state -> Result.Failed
            url.queryParameter("error") == "access_denied" -> Result.Denied
            code.isNullOrEmpty() -> Result.Failed
            else -> Result.Code(code)
        }
    }

    companion object {
        const val CALLBACK_HOST = "clpr.tv"
        const val CALLBACK_PATH = "/app/signed-in"

        fun isCallback(link: String): Boolean {
            val url = link.toHttpUrlOrNull() ?: return false
            return url.isHttps && url.host == CALLBACK_HOST && url.encodedPath == CALLBACK_PATH
        }

        private fun random() = encode(ByteArray(32).also(SecureRandom()::nextBytes))

        private fun encode(bytes: ByteArray) =
            Base64.UrlSafe.withPadding(Base64.PaddingOption.ABSENT).encode(bytes)
    }
}
