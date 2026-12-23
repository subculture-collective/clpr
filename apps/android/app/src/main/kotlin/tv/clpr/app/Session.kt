package tv.clpr.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch

/** Who is signed in, and what the app should do about it. Use it on the main thread. */
class Session(
    val api: ApiClient,
    private val scope: CoroutineScope = MainScope(),
    /** Clears what the app kept on the device for the person who signs out. */
    private val onSignOut: () -> Unit = {},
) {
    /** A request to sign in. [purpose] completes "Sign in to …", and [action] runs once that worked. */
    class Prompt(val purpose: String? = null, val action: () -> Unit = {})

    /** A short message over the current screen. */
    class Notice(val text: String, val isProblem: Boolean)

    var account by mutableStateOf(api.credentials.session?.account)
        private set

    /** Changes when someone signs out, so every screen starts over without their data. */
    var generation by mutableIntStateOf(0)
        private set
    var prompt by mutableStateOf<Prompt?>(null)
    /** Unread notifications, for the badge. */
    var unread by mutableIntStateOf(0)
    var notice by mutableStateOf<Notice?>(null)

    /** A clip to choose a playlist for. The app then shows the playlists. */
    var clipToAdd by mutableStateOf<Clip?>(null)

    /** Counts moderation decisions, so their lists know when to load again. */
    var moderationVersion by mutableIntStateOf(0)

    /** Counts the changes to each part of the library, so its screens know when to load again. */
    private val changes = mutableStateMapOf<LibraryPart, Int>()
    /** Set after a sign-in by someone who hasn't said what they want to see. */
    var offersInterests by mutableStateOf(false)
    val isSignedIn get() = account != null

    /** Clips as they were left by a vote or a save, so every screen showing one agrees. */
    private val marks = mutableStateMapOf<String, Clip>()
    private val rowTags = mutableMapOf<String, List<ClipTag>>()

    init {
        scope.launch {
            api.credentials.endings.collect {
                if (!isSignedIn) return@collect
                forget()
                show("Your session ended. Sign in again to continue.", isProblem = true)
            }
        }
        refreshAccount()
    }

    /** Brings the saved account up to date. */
    fun refreshAccount() {
        if (!isSignedIn) return
        scope.launch {
            try {
                val found = api.account()
                if (!isSignedIn) return@launch
                account = found
                api.credentials.remember(found)
            } catch (_: ApiError) {
            }
        }
    }

    fun refreshUnread() {
        if (!isSignedIn) return
        scope.launch {
            try {
                val found = api.unreadNotifications()
                if (isSignedIn) unread = found
            } catch (_: ApiError) {
            }
        }
    }

    /**
     * Runs [action] now, or after signing in if nobody is. It keeps running when its screen
     * closes. If it fails, a notice says [failure], like "Couldn't save the clip."
     */
    fun perform(purpose: String, failure: String, action: suspend () -> Unit) {
        val run = {
            scope.launch {
                try {
                    action()
                } catch (error: ApiError) {
                    show(error, failure)
                }
            }
            Unit
        }
        if (isSignedIn) run() else prompt = Prompt(purpose, run)
    }

    /** Finishes signing in, then does what the person came for. */
    suspend fun signIn(tokens: Tokens) {
        api.credentials.begin(tokens)
        try {
            val found = api.account()
            api.credentials.remember(found)
            account = found
        } catch (error: Throwable) {
            api.credentials.end()
            throw error
        }
        val action = prompt?.action
        prompt = null
        action?.invoke()
    }

    /** A first sign-in gets one chance to choose; failing to ask is no loss. */
    fun offerInterests() {
        scope.launch {
            try {
                val found = api.interests()
                if (isSignedIn && !found.onboardingCompleted) offersInterests = true
            } catch (_: ApiError) {
            }
        }
    }

    /** Ends every session of this account, on every device. */
    suspend fun signOutEverywhere() {
        api.text(Method.POST, "auth/logout-all")
        api.credentials.end()
        forget()
        onSignOut()
        show("Signed out everywhere.")
    }

    fun signOut() {
        val token = api.credentials.end()
        forget()
        onSignOut()
        if (token == null) return
        scope.launch {
            try {
                api.endSession(token)
            } catch (_: ApiError) {
                // The session still ends by itself when its token expires.
            }
        }
    }

    /** Sends something that nobody needs to hear about if it fails. */
    fun send(action: suspend () -> Unit) {
        scope.launch {
            try {
                action()
            } catch (_: ApiError) {
            }
        }
    }

    /** [clip] with any vote or save made since it was loaded. */
    fun current(clip: Clip) = marks[clip.id]?.let {
        clip.copy(
            voteScore = it.voteScore, userVote = it.userVote,
            isFavorited = it.isFavorited ?: clip.isFavorited, favoriteCount = it.favoriteCount,
        )
    } ?: clip

    fun keep(clip: Clip) {
        marks[clip.id] = clip
    }

    /** A clip the server has just sent on its own is newer than what was kept. */
    fun read(clip: Clip) {
        if (clip.id in marks) keep(clip)
    }

    /** The tags for a clip's row, asked for once. */
    suspend fun tagsForRow(clipId: String): List<ClipTag> = rowTags[clipId] ?: try {
        api.tagsOfClip(clipId).also { rowTags[clipId] = it }
    } catch (_: ApiError) {
        emptyList()
    }

    fun changes(part: LibraryPart) = changes[part] ?: 0

    fun changed(part: LibraryPart) {
        changes[part] = changes(part) + 1
    }

    fun show(text: String, isProblem: Boolean = false) {
        notice = Notice(text, isProblem)
    }

    fun show(error: ApiError, failure: String) {
        if (error is ApiError.SignedOut && !isSignedIn) return
        show("$failure ${error.advice}", isProblem = true)
    }

    private fun forget() {
        account = null
        prompt = null
        offersInterests = false
        clipToAdd = null
        unread = 0
        marks.clear()
        generation++
    }
}

val LocalSession = staticCompositionLocalOf<Session> { error("No session") }
