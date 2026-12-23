package tv.clpr.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.io.File
import java.io.IOException
import java.security.GeneralSecurityException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable

/** What the app remembers about a sign-in. [expiresAt] is in milliseconds since 1970. */
@Serializable
data class SavedSession(val accessToken: String, val refreshToken: String, val expiresAt: Long, val account: Account?)

interface SessionStore {
    fun load(): SavedSession?
    fun save(session: SavedSession?)
}

/**
 * Holds the signed-in session. Only one refresh runs at a time, because each one
 * replaces the refresh token.
 */
class Credentials(
    private val store: SessionStore,
    // Its own scope, so leaving a screen can't cancel a refresh halfway.
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) {
    /** Null when signed out. Without an account, the app closed halfway through signing in. */
    @Volatile
    var session: SavedSession? = store.load()?.takeIf { it.account != null }
        private set
    private val refreshing = Mutex()
    private val ended = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    /** Fires when the server ends the session. */
    val endings: SharedFlow<Unit> = ended

    fun begin(tokens: Tokens) = replace(SavedSession(tokens.accessToken, tokens.refreshToken, tokens.expiresAt, null))

    @Synchronized
    fun remember(account: Account) {
        session?.let { replace(it.copy(account = account)) }
    }

    /** Forgets the session and returns its refresh token, so the server can end it too. */
    @Synchronized
    fun end(): String? = session?.refreshToken.also { replace(null) }

    /**
     * The access token to send, refreshed first if it is about to expire. The API answers
     * some requests as if signed out when the token is old, so waiting for a 401 isn't enough.
     */
    suspend fun accessToken(refresh: suspend (String) -> Tokens): String? {
        val current = session ?: return null
        if (current.expiresAt - System.currentTimeMillis() > 30_000) return current.accessToken
        return try {
            renew(current.accessToken, refresh)
        } catch (error: ApiError) {
            if (error is ApiError.SignedOut) throw error
            // The refresh token may still be good; try again on a later request.
            current.accessToken
        }
    }

    /** Replaces an access token that the API refused. */
    suspend fun renew(refused: String, refresh: suspend (String) -> Tokens): String = scope.async {
        refreshing.withLock {
            val current = session ?: throw ApiError.SignedOut
            if (current.accessToken != refused) return@withLock current.accessToken
            val tokens = try {
                refresh(current.refreshToken)
            } catch (error: ApiError.Server) {
                if (error.status != 401) throw error
                if (replaceIfCurrent(current, null)) ended.tryEmit(Unit)
                throw ApiError.SignedOut
            }
            val renewed = SavedSession(tokens.accessToken, tokens.refreshToken, tokens.expiresAt, current.account)
            // Someone signed out, or in as somebody else, while this was running.
            if (!replaceIfCurrent(current, renewed)) throw ApiError.SignedOut
            renewed.accessToken
        }
    }.await()

    @Synchronized
    private fun replaceIfCurrent(expected: SavedSession, next: SavedSession?): Boolean {
        val current = session
        if (current?.refreshToken != expected.refreshToken) return false
        replace(next?.copy(account = current.account))
        return true
    }

    @Synchronized
    private fun replace(next: SavedSession?) {
        session = next
        store.save(next)
    }

    private val Tokens.expiresAt get() = System.currentTimeMillis() + (expiresIn ?: 900) * 1000
}

/** Keeps the session in a file that only this app on this device can decrypt, and that backups skip. */
class KeystoreStore(context: Context) : SessionStore {
    private val file = File(context.noBackupFilesDir, "session")

    override fun load(): SavedSession? = try {
        val bytes = file.readBytes()
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, IV_SIZE))
        json.decodeFromString<SavedSession>(cipher.doFinal(bytes, IV_SIZE, bytes.size - IV_SIZE).decodeToString())
    } catch (_: IOException) {
        null
    } catch (_: GeneralSecurityException) {
        null
    } catch (_: IllegalArgumentException) {
        null
    }

    override fun save(session: SavedSession?) {
        try {
            if (session == null) {
                file.delete()
                return
            }
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, key())
            file.writeBytes(cipher.iv + cipher.doFinal(json.encodeToString(session).toByteArray()))
        } catch (_: IOException) {
            file.delete()
        } catch (_: GeneralSecurityException) {
            // The session lasts until the app closes, and nothing readable stays behind.
            file.delete()
        }
    }

    private fun key(): SecretKey {
        val keys = KeyStore.getInstance(PROVIDER).apply { load(null) }
        (keys.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).apply {
            init(
                KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build(),
            )
        }.generateKey()
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val ALIAS = "session"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val IV_SIZE = 12
    }
}

/** Keeps the session until the app closes, for tests. */
class MemoryStore(private var session: SavedSession? = null) : SessionStore {
    override fun load() = session

    override fun save(session: SavedSession?) {
        this.session = session
    }
}
