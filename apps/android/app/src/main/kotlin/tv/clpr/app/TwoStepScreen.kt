package tv.clpr.app

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import android.view.WindowManager
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import java.text.DateFormat
import java.util.Date
import kotlin.io.encoding.Base64
import kotlinx.coroutines.launch

private class TwoStep(val status: MfaStatus, val devices: List<TrustedDevice>)

/**
 * The keys and codes live only here, so they are gone with the screen and never
 * reach saved state.
 */
private class TwoStepModel(private val api: ApiClient) : ViewModel() {
    var enrollment by mutableStateOf<MfaEnrollment?>(null)
        private set
    var newCodes by mutableStateOf<List<String>?>(null)
        private set

    /** Which step is waiting for the server, and what went wrong with which. */
    var working by mutableStateOf<String?>(null)
        private set
    var problem by mutableStateOf<Pair<String, String>?>(null)
        private set

    fun start(then: () -> Unit) = run("start", then) { enrollment = api.startTwoStep() }

    fun confirm(code: String, then: () -> Unit) = run("confirm", then) {
        api.confirmTwoStep(code)
        enrollment = null
    }

    fun makeCodes(code: String, then: () -> Unit) = run("codes", then) { newCodes = api.newBackupCodes(code) }

    fun turnOff(code: String, then: () -> Unit) = run("off", then) {
        api.turnOffTwoStep(code)
        newCodes = null
    }

    fun remove(device: TrustedDevice, then: () -> Unit) =
        run("remove ${device.id}", then) { api.removeTrustedDevice(device.id) }

    private fun run(step: String, then: () -> Unit, request: suspend () -> Unit) {
        if (working != null) return
        working = step
        problem = null
        viewModelScope.launch {
            try {
                request()
                then()
            } catch (error: ApiError) {
                problem = step to when {
                    (error as? ApiError.Server)?.status == 400 -> "That code isn't right. Check it and try again."
                    error is ApiError.RateLimited -> "Too many tries. ${error.advice}"
                    else -> "That didn't work. ${error.advice}"
                }
            } finally {
                working = null
            }
        }
    }
}

@Composable
fun TwoStepScreen(api: ApiClient, onBack: () -> Unit) = Screen("Two-step sign-in", onBack) { modifier ->
    val loaded = viewModel(key = "two-step") {
        LoadedModel {
            val status = api.mfaStatus()
            TwoStep(status, if (status.enabled) api.trustedDevices() else emptyList())
        }
    }
    val model = viewModel { TwoStepModel(api) }
    Loaded(loaded, "two-step sign-in settings", modifier) { data ->
        Column(
            Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp),
            Arrangement.spacedBy(12.dp),
        ) {
            val enrollment = model.enrollment
            when {
                data.status.enabled -> On(data, model, loaded::reload)
                enrollment != null -> Setup(enrollment, model, loaded::reload)
                else -> Off(data.status, model)
            }
        }
    }
    if (model.enrollment != null || model.newCodes != null) HideFromScreenshots()
}

@Composable
private fun Off(status: MfaStatus, model: TwoStepModel) {
    Text(
        "Signing in on a new device asks for a code from an authenticator app, as well as Twitch.",
        color = Theme.textSecondary, style = Theme.body,
    )
    if (status.required) Text("Your role requires it.", color = Theme.warning, style = Theme.body)
    Problem(model, "start")
    PrimaryButton("Turn on two-step sign-in", isWorking = model.working == "start") { model.start {} }
}

@Composable
private fun Setup(enrollment: MfaEnrollment, model: TwoStepModel, reload: () -> Unit) {
    val context = LocalContext.current
    val session = LocalSession.current
    val account = session.account?.username.orEmpty()
    Step("1. Add the key to your authenticator app")
    SecondaryButton("Open authenticator app") {
        val address = "otpauth://totp/Clipper:${Uri.encode(account)}?secret=${enrollment.secret}&issuer=Clipper"
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, address.toUri()))
        } catch (_: ActivityNotFoundException) {
            session.show("No authenticator app opened. Copy the setup key into one instead.", isProblem = true)
        }
    }
    Text("Or copy this setup key into it:", color = Theme.textSecondary, style = Theme.body)
    SelectionContainer { Text(enrollment.secret, color = Theme.textPrimary, style = Theme.data) }
    SecondaryButton("Copy setup key") { context.copySecret(session, enrollment.secret) }
    Text("Using another device for codes? Scan this.", color = Theme.textSecondary, style = Theme.body)
    QrCode(enrollment.qrCodeUrl)
    Step("2. Save your backup codes")
    Codes(enrollment.backupCodes)
    Step("3. Enter the code from your app")
    CodeForm("confirm", "Turn on", model) { model.confirm(it, reload) }
}

@Composable
private fun On(data: TwoStep, model: TwoStepModel, reload: () -> Unit) {
    var removing by remember { mutableStateOf<TrustedDevice?>(null) }
    val since = data.status.enrolledAt?.let { " since ${date(it.toEpochMilliseconds())}" }.orEmpty()
    Text("Two-step sign-in is on$since.", color = Theme.link, style = Theme.body)

    Step("Backup codes")
    val newCodes = model.newCodes
    if (newCodes != null) {
        Codes(newCodes)
    } else {
        Text(
            "${data.status.backupCodesRemaining} unused codes left. New codes replace all old ones.",
            color = Theme.textSecondary, style = Theme.body,
        )
        CodeForm("codes", "Make new codes", model) { model.makeCodes(it, reload) }
    }

    HorizontalDivider(color = Theme.border)
    Step("Trusted devices")
    if (data.devices.isEmpty()) {
        Text("None. You'll be asked for a code every time you sign in.", color = Theme.textSecondary, style = Theme.body)
    }
    data.devices.forEach { device ->
        val name = device.deviceName?.ifBlank { null } ?: "Unknown device"
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(name, color = Theme.textPrimary, style = Theme.body)
                Text(
                    "Trusted until ${date(device.expiresAt.toEpochMilliseconds())}",
                    color = Theme.textTertiary, style = Theme.data,
                )
            }
            TextButton({ removing = device }) { Text("Remove", color = Theme.link, style = Theme.body) }
        }
        Problem(model, "remove ${device.id}")
    }

    HorizontalDivider(color = Theme.border)
    Step("Turn off two-step sign-in")
    if (data.status.required) {
        Text(
            "Your role requires it. Turning it off blocks moderation and admin actions.",
            color = Theme.warning, style = Theme.body,
        )
    }
    CodeForm("off", "Turn off", model) { model.turnOff(it, reload) }

    removing?.let { device ->
        ConfirmDialog("Remove this trusted device?", "It will need a code next time.", "Remove", { removing = null }) {
            model.remove(device, reload)
        }
    }
}

private fun date(milliseconds: Long) = DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(milliseconds))

@Composable
private fun Step(text: String) = Text(text, color = Theme.textPrimary, style = Theme.title)

@Composable
private fun Problem(model: TwoStepModel, step: String) {
    val (at, text) = model.problem ?: return
    if (at == step) Text(text, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, Theme.warning, style = Theme.body)
}

/** Asks for the six digits, which a step needs before it happens. */
@Composable
private fun CodeForm(step: String, action: String, model: TwoStepModel, onSubmit: (String) -> Unit) {
    var code by remember { mutableStateOf("") }
    val digits = code.filter(Char::isDigit)
    OutlinedTextField(
        code, { code = it.take(7) }, Modifier.fillMaxWidth(), textStyle = Theme.title,
        label = { Text("Code to ${action.lowercase()}", style = Theme.body) },
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
        singleLine = true, shape = RectangleShape,
    )
    Problem(model, step)
    PrimaryButton(action, enabled = digits.length == 6, isWorking = model.working == step) {
        onSubmit(digits)
        code = ""
    }
}

@Composable
private fun Codes(codes: List<String>) {
    val context = LocalContext.current
    val session = LocalSession.current
    Text(
        "Each code signs you in once if you lose your authenticator. They won't be shown again.",
        color = Theme.textSecondary, style = Theme.body,
    )
    SelectionContainer {
        Text(codes.joinToString("\n"), color = Theme.textPrimary, style = Theme.data)
    }
    SecondaryButton("Copy backup codes") { context.copySecret(session, codes.joinToString("\n")) }
}

@Composable
private fun QrCode(address: String) {
    val image = remember(address) {
        try {
            val bytes = Base64.decode(address.substringAfter("base64,"))
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap()
        } catch (_: IllegalArgumentException) {
            null
        }
    } ?: return
    Image(image, "QR code for your authenticator app", Modifier.size(200.dp).background(Color.White).padding(8.dp))
}

/** Copies something secret, which keeps it out of the clipboard's preview. */
private fun Context.copySecret(session: Session, text: String) {
    val clip = ClipData.newPlainText("clpr", text)
    // ClipDescription.EXTRA_IS_SENSITIVE, written out because the constant is new in Android 13.
    clip.description.extras = PersistableBundle().apply { putBoolean("android.content.extra.IS_SENSITIVE", true) }
    getSystemService(ClipboardManager::class.java).setPrimaryClip(clip)
    // Android 13 and later say so themselves.
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) session.show("Copied.")
}

/** Keeps the window out of screenshots and the recent apps list while it is shown. */
@Composable
private fun HideFromScreenshots() {
    val window = LocalActivity.current?.window ?: return
    DisposableEffect(window) {
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        onDispose { window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE) }
    }
}
