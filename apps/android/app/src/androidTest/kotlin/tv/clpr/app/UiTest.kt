package tv.clpr.app

import android.content.Context
import android.graphics.Bitmap
import android.os.SystemClock
import androidx.compose.ui.test.DeviceConfigurationOverride
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.FontScale
import androidx.compose.ui.test.ForcedSize
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isRoot
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.then
import androidx.compose.ui.test.tryPerformAccessibilityChecks
import androidx.compose.ui.unit.DpSize
import androidx.test.platform.app.InstrumentationRegistry
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResultUtils.matchesCheck
import com.google.android.apps.common.testing.accessibility.framework.checks.RedundantDescriptionCheck
import com.google.android.apps.common.testing.accessibility.framework.integrations.espresso.AccessibilityValidator
import java.io.File
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule

/** Runs the whole app against stubbed answers. */
@OptIn(ExperimentalTestApi::class)
abstract class UiTest {
    @get:Rule
    val rule = createComposeRule()

    /** The first tab's choice and saved searches stay on the device; one test must not pass them to the next. */
    @Before
    fun forgetWhatTheDeviceKept() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        listOf("drafts", "feed", "search", "submission").forEach { context.getSharedPreferences(it, Context.MODE_PRIVATE).edit().clear().commit() }
    }

    /** Contrast is only checked with screenshots, which are off by default. */
    @Before
    fun setUp() = rule.enableAccessibilityChecks(
        AccessibilityValidator().setRunChecksFromRootView(true).setCaptureScreenshots(true)
            .setThrowExceptionFor(AccessibilityCheckResultType.WARNING)
            // clpr.tv has real clips, and one of their titles can say "tap".
            .apply { if (readsWebsite) setSuppressingResultMatcher(matchesCheck(RedundantDescriptionCheck::class.java)) },
    )

    /** Whether the test runs with -Pandroid.testInstrumentationRunnerArguments.live=1. */
    protected val readsWebsite get() = InstrumentationRegistry.getArguments().getString("live") == "1"

    protected fun launch(vararg responses: Pair<Int, String>, fontScale: Float = 1f, size: DpSize? = null): StubApi =
        launch(StubApi(*responses), fontScale, size)

    /** Starts signed in when there is an [account]. */
    protected fun launch(stubs: List<Stub>, account: Account? = null, fontScale: Float = 1f): StubApi =
        launch(StubApi(stubs, account), fontScale, null)

    private fun launch(api: StubApi, fontScale: Float, size: DpSize?): StubApi {
        val session = Session(api.client)
        rule.setContent {
            val sized = size?.let { DeviceConfigurationOverride.ForcedSize(it) } ?: DeviceConfigurationOverride { it() }
            DeviceConfigurationOverride(DeviceConfigurationOverride.FontScale(fontScale) then sized) { ClprApp(session) }
        }
        return api
    }

    protected fun waitFor(matcher: SemanticsMatcher, timeoutMillis: Long = 10_000) =
        rule.waitUntilAtLeastOneExists(matcher, timeoutMillis)

    /** Waits for something to tap, then taps it. */
    protected fun tap(matcher: SemanticsMatcher, timeoutMillis: Long = 10_000) {
        waitFor(matcher and hasClickAction(), timeoutMillis)
        rule.onNode(matcher and hasClickAction()).performClick()
    }

    /** Taps the button at the end of a form, which the keyboard may have pushed out of sight. */
    protected fun submit(title: String) {
        rule.onNode(hasText(title) and hasClickAction()).performScrollTo()
        tap(hasText(title))
    }

    protected fun openTab(name: String) = rule.onNode(hasText(name) and hasClickAction()).performClick()

    /** Opens the row whose spoken label starts with [title]. */
    protected fun openRow(title: String) {
        val row = hasContentDescription("$title, ", substring = true)
        waitFor(row)
        rule.onNode(row).performScrollTo().performClick()
    }

    /** Checks the window on top, which is a dialog when one is open. */
    protected fun checkAccessibility() {
        rule.waitForIdle()
        rule.onAllNodes(isRoot()).onLast().tryPerformAccessibilityChecks()
    }

    /** Saves a screenshot; Gradle copies it to build/outputs. */
    protected fun shot(name: String) {
        rule.waitForIdle()
        val folder = InstrumentationRegistry.getArguments().getString("additionalTestOutputDir") ?: return
        // The display shows a frame a little after Compose is done with it.
        SystemClock.sleep(400)
        val picture = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot() ?: return
        File(folder).mkdirs()
        File(folder, "$name.png").outputStream().use { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    /**
     * Runs the app against the disposable backend from scripts/mobile-backend.sh, signed in as
     * one of its accounts. Skips the test unless it runs with
     * -PclprApi=… -Pandroid.testInstrumentationRunnerArguments.live=local.
     */
    protected fun launchLive(username: String? = "mobile-viewer"): Session {
        assumeTrue(InstrumentationRegistry.getArguments().getString("live") == "local")
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        KeystoreStore(context).save(null)
        val session = Session(ApiClient.live(context))
        if (username != null) kotlinx.coroutines.runBlocking { session.signIn(session.api.signInAsTestAccount(username)) }
        rule.setContent { ClprApp(session) }
        return session
    }
}
