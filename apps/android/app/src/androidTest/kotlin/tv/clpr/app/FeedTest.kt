package tv.clpr.app

import androidx.compose.ui.test.DeviceConfigurationOverride
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.FontScale
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.test.tryPerformAccessibilityChecks
import androidx.test.platform.app.InstrumentationRegistry
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.integrations.espresso.AccessibilityValidator
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

@OptIn(ExperimentalTestApi::class)
class FeedTest {
    @get:Rule
    val rule = createComposeRule()

    private val fixtureClip = "Native contract fixture, Fixture channel, Fixture category, 42 views"
    private val firstPage = fixture("clips-populated").replace("\"has_next\": false", "\"has_next\": true")
    private val secondPage = fixture("clips-populated")
        .replace("00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000002")
        .replace("Native contract fixture", "Second page")

    /** Contrast is only checked with screenshots, which are off by default. */
    @Before
    fun setUp() = rule.enableAccessibilityChecks(
        AccessibilityValidator().setRunChecksFromRootView(true).setCaptureScreenshots(true)
            .setThrowExceptionFor(AccessibilityCheckResultType.WARNING),
    )

    @Test
    fun showsClips() {
        launch(200 to fixture("clips-populated"))
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
        rule.onRoot().tryPerformAccessibilityChecks()
    }

    @Test
    fun showsAnEmptyFeed() {
        launch(200 to fixture("clips-empty"))
        waitFor(hasText("No clips yet"))
        rule.onRoot().tryPerformAccessibilityChecks()
    }

    @Test
    fun recoversFromAFailedLoad() {
        launch(0 to "", 200 to fixture("clips-populated"))
        waitFor(hasText("You're offline"))
        rule.onNodeWithText("Try again").performClick()
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
    }

    @Test
    fun loadsTheNextPageAndRetriesIt() {
        val api = launch(200 to firstPage, 0 to "", 200 to secondPage)
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
        rule.onNode(hasScrollAction()).performScrollToNode(hasText("Try again"))
        rule.onNodeWithText("Try again").performClick()
        waitFor(hasContentDescription("Number 2, Second page", substring = true))
        assertEquals(listOf("1", "2", "2"), api.requests.map { it.queryParameter("page") })
    }

    @Test
    fun aFailedRefreshKeepsTheClips() {
        launch(200 to fixture("clips-populated"), 0 to "")
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
        rule.onNode(hasScrollAction()).performTouchInput { swipeDown() }
        waitFor(hasText("Couldn't refresh.", substring = true))
        rule.onNode(hasContentDescription("Number 1, $fixtureClip")).assertIsDisplayed()
    }

    @Test
    fun theLargestTextStaysReadable() {
        launch(0 to "", 200 to fixture("clips-populated"), fontScale = 2f)
        waitFor(hasText("You're offline"))
        rule.onNodeWithText("Try again").performClick()
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
        rule.onRoot().tryPerformAccessibilityChecks()
    }

    /** Loads the real feed and its second page. */
    @Test
    fun showsTheLiveFeed() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("live") == "1")
        rule.setContent { ClprApp(ApiClient.live()) }
        waitFor(hasContentDescription("Number 1, ", substring = true), 30_000)
        rule.onNode(hasScrollAction()).performScrollToNode(hasContentDescription("Loading more clips"))
        waitFor(hasContentDescription("Number 26, ", substring = true), 30_000)
    }

    private fun launch(vararg responses: Pair<Int, String>, fontScale: Float = 1f): StubApi {
        val api = StubApi(*responses)
        rule.setContent {
            DeviceConfigurationOverride(DeviceConfigurationOverride.FontScale(fontScale)) { ClprApp(api.client) }
        }
        return api
    }

    private fun waitFor(matcher: SemanticsMatcher, timeoutMillis: Long = 10_000) =
        rule.waitUntilAtLeastOneExists(matcher, timeoutMillis)
}
