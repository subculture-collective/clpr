package tv.clpr.app

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.edit
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import coil3.compose.AsyncImage
import kotlinx.coroutines.launch

/** Offers setup to someone new who just signed in, once on this device for each account. */
@Composable
fun OnboardingOffer(session: Session) {
    val context = LocalContext.current
    var account by rememberSaveable { mutableStateOf<String?>(null) }
    val newcomer = session.newcomer
    LaunchedEffect(newcomer) {
        if (newcomer == null) return@LaunchedEffect
        val offered = context.getSharedPreferences("onboarding", Context.MODE_PRIVATE)
        try {
            if (!offered.getBoolean(newcomer, false) && session.api.needsOnboarding()) {
                offered.edit { putBoolean(newcomer, true) }
                account = newcomer
            }
        } catch (_: ApiError) {
        }
        session.newcomer = null
    }
    val shown = account?.takeIf { it == session.account?.id } ?: return
    OnboardingDialog(viewModel(key = "onboarding-$shown") { OnboardingModel(session.api) }, shown) { account = null }
}

class OnboardingModel(private val api: ApiClient) : ViewModel() {
    var step by mutableStateOf(OnboardingStep.Creators)
    val picks = mutableStateMapOf<OnboardingStep, List<String>>()
    var isSaving by mutableStateOf(false)
        private set
    var hasFailed by mutableStateOf(false)
        private set
    var isDone by mutableStateOf(false)
        private set
    val count get() = picks.values.sumOf { it.size }

    fun toggle(id: String) {
        val chosen = picks[step].orEmpty()
        picks[step] = if (id in chosen) chosen - id else chosen + id
    }

    fun finish() {
        if (count == 0) {
            isDone = true
            return
        }
        isSaving = true
        hasFailed = false
        viewModelScope.launch {
            try {
                api.completeOnboarding(picks)
                isDone = true
            } catch (_: ApiError) {
                hasFailed = true
            }
            isSaving = false
        }
    }
}

@Composable
private fun OnboardingDialog(model: OnboardingModel, account: String, onDismiss: () -> Unit) {
    LaunchedEffect(model.isDone) { if (model.isDone) onDismiss() }
    val close = { if (!model.isSaving) onDismiss() }
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val step = model.step
        Screen(
            "Step ${step.ordinal + 1} of ${OnboardingStep.entries.size}",
            actions = { TextButton(close) { Text("Skip for now", color = Theme.link, style = Theme.body) } },
        ) { modifier ->
            val api = LocalSession.current.api
            val options = viewModel(key = "onboarding-$account-$step") { LoadedModel { api.onboardingOptions(step) } }
            Column(modifier.fillMaxSize()) {
                Loaded(options, "choices", Modifier.weight(1f)) { Choices(model, it) }
                Footer(model)
            }
        }
    }
}

@Composable
private fun Choices(model: OnboardingModel, options: List<OnboardingOption>) {
    val step = model.step
    val chosen = model.picks[step].orEmpty()
    LazyColumn(Modifier.fillMaxSize()) {
        item {
            Column(Modifier.padding(16.dp), Arrangement.spacedBy(4.dp)) {
                Text(step.title, Modifier.semantics { heading() }, Theme.textPrimary, style = Theme.title)
                Text(step.detail, color = Theme.textSecondary, style = Theme.body)
                if (options.isEmpty()) {
                    Text(
                        "No choices are available for this step. You can continue or skip for now.",
                        color = Theme.textSecondary, style = Theme.body,
                    )
                }
            }
        }
        items(options, key = { it.id }) { option ->
            val isPicked = option.id in chosen
            val enabled = !model.isSaving && (isPicked || chosen.size < MOST_PER_STEP)
            Row(
                Modifier.fillMaxWidth()
                    .toggleable(isPicked, enabled, Role.Checkbox) { model.toggle(option.id) }
                    .heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 8.dp),
                Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
            ) {
                if (step == OnboardingStep.Creators) {
                    Box(Modifier.width(72.dp).aspectRatio(16f / 9).background(Theme.surface)) {
                        AsyncImage(option.picture, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                    }
                }
                Column(Modifier.weight(1f)) {
                    Text(option.title, color = Theme.textPrimary, style = Theme.title)
                    option.detail?.let { Text(it, color = Theme.textSecondary, style = Theme.body) }
                }
                Checkbox(isPicked, onCheckedChange = null, enabled = enabled)
            }
        }
    }
}

@Composable
private fun Footer(model: OnboardingModel) {
    val step = model.step
    val isFull = model.picks[step].orEmpty().size >= MOST_PER_STEP
    Column(
        Modifier.fillMaxWidth().background(Theme.surface).navigationBarsPadding().padding(16.dp),
        Arrangement.spacedBy(8.dp),
    ) {
        if (model.hasFailed) {
            Text(
                "That did not save. Your picks are still here, so try again.",
                color = Theme.warning, style = Theme.body,
            )
        }
        Text(
            if (isFull) "${model.count} selected. That's the most for this step." else "${model.count} selected",
            color = Theme.textSecondary, style = Theme.data,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OnboardingStep.entries.getOrNull(step.ordinal - 1)?.let { previous ->
                SecondaryButton("Back", Modifier.weight(1f), enabled = !model.isSaving) { model.step = previous }
            }
            val next = OnboardingStep.entries.getOrNull(step.ordinal + 1)
            if (next != null) {
                PrimaryButton("Continue", Modifier.weight(1f)) { model.step = next }
            } else {
                val title = if (model.count == 0) "Browse clips" else "Build my feed"
                PrimaryButton(title, Modifier.weight(1f), isWorking = model.isSaving, onClick = model::finish)
            }
        }
    }
}
