package tv.clpr.app

import android.content.ActivityNotFoundException
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.browser.auth.AuthTabIntent
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.net.toUri
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch

/** Signs in with Twitch, and then with a code for accounts that need one. */
class SignInModel(private val session: Session, private val saved: SavedStateHandle) : ViewModel() {
    /** Set when the account needs a code from its authenticator app. */
    var challenge by mutableStateOf<String?>(null)
        private set
    var problem by mutableStateOf<String?>(null)
    var isWorking by mutableStateOf(false)
        private set
    val offersTestAccounts = BuildConfig.DEBUG && session.api.baseUrl.host != TwitchSignIn.CALLBACK_HOST

    /** Returns the address to open in the browser. */
    fun start(): String {
        val attempt = TwitchSignIn()
        // Android can close the app while the browser is open.
        saved["state"] = attempt.state
        saved["verifier"] = attempt.verifier
        problem = null
        return attempt.url(session.api.baseUrl)
    }

    /** Continues with the address that the browser came back to. */
    fun finish(callback: String) {
        val attempt = TwitchSignIn(saved.remove<String>("state") ?: return, saved.remove<String>("verifier") ?: return)
        // The request to sign in is gone if Android closed the app in the meantime.
        if (session.prompt == null) session.prompt = Session.Prompt()
        when (val result = attempt.read(callback)) {
            TwitchSignIn.Result.Denied -> problem = "Twitch didn't share your account, so you're not signed in."
            TwitchSignIn.Result.Failed -> problem = FAILED
            is TwitchSignIn.Result.Code -> work {
                val answer = session.api.finishSignIn(attempt, result.code)
                val tokens = answer.tokens
                if (answer.mfaRequired) {
                    challenge = answer.mfaChallenge
                } else if (tokens != null) {
                    signIn(tokens)
                } else {
                    throw ApiError.InvalidResponse
                }
            }
        }
    }

    fun verify(code: String) {
        val challenge = challenge ?: return
        work {
            signIn(session.api.verifyCode(code.filterNot { it.isWhitespace() || it == '-' }.uppercase(), challenge))
            this.challenge = null
        }
    }

    fun useTestAccount(username: String) = work { session.signIn(session.api.signInAsTestAccount(username)) }

    private suspend fun signIn(tokens: Tokens) {
        // Someone who signed in to do one thing isn't interrupted.
        val cameForNothingElse = session.prompt?.purpose == null
        session.signIn(tokens)
        if (cameForNothingElse) session.offerInterests()
    }

    fun close() {
        session.prompt = null
        challenge = null
        problem = null
    }

    private fun work(step: suspend () -> Unit) {
        if (isWorking) return
        problem = null
        isWorking = true
        viewModelScope.launch {
            try {
                step()
            } catch (error: ApiError) {
                report(error)
            } finally {
                isWorking = false
            }
        }
    }

    private fun report(error: ApiError) {
        val server = error as? ApiError.Server
        if (server?.code == "MFA_CHALLENGE_EXPIRED" || server?.code == "MFA_CHALLENGE_EXHAUSTED") {
            challenge = null
            problem = "That took too long or used too many codes. Start again with Twitch."
            return
        }
        problem = when {
            error is ApiError.Offline -> "You're offline. ${error.advice}"
            server?.status == 401 && challenge != null -> "That code isn't right. Check it and try again."
            server?.status == 403 && server.message != null -> server.message
            else -> FAILED
        }
    }

    private companion object {
        const val FAILED = "Signing in didn't work. Try again in a moment."
    }
}

@Composable
fun SignInDialog(model: SignInModel, purpose: String?) {
    Dialog(model::close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Screen(if (model.challenge == null) "Sign in" else "Enter your code", model::close) { modifier ->
            Column(
                modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
            ) { if (model.challenge == null) TwitchStep(model, purpose) else CodeStep(model) }
        }
    }
}

@Composable
private fun TwitchStep(model: SignInModel, purpose: String?) {
    val browser = rememberLauncherForActivityResult(AuthTabIntent.AuthenticateUserResultContract()) { result ->
        val callback = result.resultUri
        when {
            callback != null -> model.finish(callback.toString())
            result.resultCode != AuthTabIntent.RESULT_CANCELED ->
                model.problem = "Android couldn't return to this app from the browser. Try again in a moment."
        }
    }
    val uriHandler = LocalUriHandler.current
    Text(
        purpose?.let { "Sign in to $it." } ?: "Sign in to vote, comment, and keep clips and playlists.",
        color = Theme.textPrimary, style = Theme.title,
    )
    Text(
        "clpr uses your Twitch account. It receives your Twitch name, picture and email address, and never your password.",
        color = Theme.textSecondary, style = Theme.body,
    )
    model.problem?.let { Text(it, color = Theme.warning, style = Theme.body) }
    PrimaryButton("Continue with Twitch", isWorking = model.isWorking) {
        try {
            // Browsers without Auth Tab open an ordinary tab, which comes back through the manifest's link.
            AuthTabIntent.Builder().build()
                .launch(browser, model.start().toUri(), TwitchSignIn.CALLBACK_HOST, TwitchSignIn.CALLBACK_PATH)
        } catch (_: ActivityNotFoundException) {
            model.problem = "Signing in needs a web browser. Install one and try again."
        }
    }
    Text("By continuing, you agree to our terms and privacy policy.", color = Theme.textSecondary, style = Theme.body)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        TextButton({ uriHandler.openUri(Website.TERMS) }) { Text("Terms", color = Theme.link, style = Theme.body) }
        TextButton({ uriHandler.openUri(Website.PRIVACY) }) { Text("Privacy policy", color = Theme.link, style = Theme.body) }
    }
    if (model.offersTestAccounts) {
        var name by rememberSaveable { mutableStateOf("mobile-viewer") }
        OutlinedTextField(
            name, { name = it }, Modifier.fillMaxWidth(), textStyle = Theme.body,
            label = { Text("Test account", style = Theme.body) }, singleLine = true, shape = RectangleShape,
        )
        SecondaryButton("Use a test account", enabled = !model.isWorking) { model.useTestAccount(name) }
    }
}

@Composable
private fun CodeStep(model: SignInModel) {
    var code by rememberSaveable { mutableStateOf("") }
    Text(
        "Type the 6-digit code from your authenticator app, or one of your backup codes.",
        color = Theme.textSecondary, style = Theme.body,
    )
    OutlinedTextField(
        code, { code = it }, Modifier.fillMaxWidth().semantics { contentType = ContentType.SmsOtpCode },
        textStyle = Theme.title, label = { Text("Code", style = Theme.body) },
        keyboardOptions = KeyboardOptions(KeyboardCapitalization.Characters, autoCorrectEnabled = false, KeyboardType.Ascii, ImeAction.Go),
        keyboardActions = KeyboardActions { model.verify(code) },
        singleLine = true, shape = RectangleShape,
    )
    model.problem?.let { Text(it, color = Theme.warning, style = Theme.body) }
    PrimaryButton("Sign in", enabled = code.trim().length >= 6, isWorking = model.isWorking) { model.verify(code) }
}
