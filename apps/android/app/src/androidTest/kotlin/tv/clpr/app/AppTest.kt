package tv.clpr.app

import androidx.compose.ui.test.DeviceConfigurationOverride
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.FontScale
import androidx.compose.ui.test.ForcedSize
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.accessibility.disableAccessibilityChecks
import androidx.compose.ui.test.junit4.accessibility.enableAccessibilityChecks
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeDown
import androidx.compose.ui.test.then
import androidx.compose.ui.test.tryPerformAccessibilityChecks
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import androidx.test.platform.app.InstrumentationRegistry
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.integrations.espresso.AccessibilityValidator
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test

@OptIn(ExperimentalTestApi::class)
class AppTest {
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

    @Test
    fun opensAClipAndGoesBack() {
        launch(200 to fixture("clips-populated"), 200 to fixture("clip-detail"))
        openFixtureClip()
        waitFor(hasText("Clipped by Fixture creator"))
        waitFor(hasText("Watch on Twitch"))
        rule.onRoot().tryPerformAccessibilityChecks()
        rule.onNodeWithContentDescription("Back").performClick()
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
    }

    @Test
    fun showsARemovedClip() {
        launch(200 to fixture("clips-populated"), 404 to fixture("clip-removed"))
        openFixtureClip()
        waitFor(hasText("Clip unavailable"))
        rule.onNodeWithContentDescription("Play clip").assertDoesNotExist()
        rule.onNodeWithText("Try again").assertDoesNotExist()
    }

    @Test
    fun anOfflineClipKeepsWhatTheListKnew() {
        launch(200 to fixture("clips-populated"), 0 to "")
        openFixtureClip()
        waitFor(hasText("Clipped by Fixture creator"))
    }

    @Test
    fun narrowPhonesPlayOnlySideways() {
        launch(200 to fixture("clips-populated"), 200 to fixture("clip-detail"), size = DpSize(360.dp, 740.dp))
        openFixtureClip()
        waitFor(hasText("Turn your phone sideways to play this clip here."))
        rule.onNodeWithContentDescription("Play clip").assertDoesNotExist()
        rule.onRoot().tryPerformAccessibilityChecks()
    }

    @Test
    fun aPhoneOnItsSideShowsThePlayerAndBack() {
        // The layout is shrunk to fit the emulator, so touch targets measure too small.
        rule.disableAccessibilityChecks()
        launch(200 to fixture("clips-populated"), 200 to fixture("clip-detail"), size = DpSize(740.dp, 480.dp))
        openFixtureClip()
        waitFor(hasContentDescription("Play clip"))
        rule.onNodeWithText("Clipped by Fixture creator").assertDoesNotExist()
        rule.onNodeWithContentDescription("Back").performClick()
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
    }

    @Test
    fun searchesRecoversAndOpensAResult() {
        val api = launch(
            200 to fixture("clips-populated"), 200 to fixture("search-empty"), 429 to fixture("search-rate-limited"),
            200 to fixture("search-populated"), 200 to fixture("clip-detail"),
        )
        openTab("Search")
        waitFor(hasText("Find a clip"))
        rule.onNode(hasSetTextAction()).performTextInput("fixture")
        rule.onNode(hasSetTextAction()).performImeAction()
        waitFor(hasText("No clips found"))
        rule.onNodeWithText("Said in clip").performClick()
        waitFor(hasText("Too many requests"))
        rule.onNodeWithText("Try again").performClick()
        val result = hasContentDescription("$fixtureClip, Transcript: A fixture phrase")
        waitFor(result)
        rule.onRoot().tryPerformAccessibilityChecks()
        assertEquals("fixture", api.requests.last().queryParameter("said"))
        rule.onNode(result).performClick()
        waitFor(hasText("Clipped by Fixture creator"))
        rule.onNodeWithContentDescription("Back").performClick()
        waitFor(result)
        openTab("Hot")
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
        openTab("Search")
        waitFor(result)
    }

    /** Loads the real feed and its second page. */
    @Test
    fun showsTheLiveFeed() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("live") == "1")
        rule.setContent { ClprApp(ApiClient.live()) }
        waitFor(hasContentDescription("Number 1, ", substring = true), 30_000)
        rule.onNode(hasScrollAction()).performScrollToNode(hasContentDescription("Loading more clips"))
        waitFor(hasContentDescription("Number 26, ", substring = true), 30_000)
        rule.onNode(hasContentDescription("Number 26, ", substring = true)).performClick()
        waitFor(hasText("Watch on Twitch"))
        rule.onNodeWithContentDescription("Play clip").performClick()
        rule.waitUntilDoesNotExist(hasContentDescription("Play clip"))
    }

    /** Searches the real API for a spoken phrase. */
    @Test
    fun searchesLive() {
        assumeTrue(InstrumentationRegistry.getArguments().getString("live") == "1")
        rule.setContent { ClprApp(ApiClient.live()) }
        openTab("Search")
        rule.onNodeWithText("Said in clip").performClick()
        rule.onNode(hasSetTextAction()).performTextInput("okay")
        rule.onNode(hasSetTextAction()).performImeAction()
        waitFor(hasContentDescription("Transcript: ", substring = true), 30_000)
    }

    private fun openTab(name: String) = rule.onNode(hasText(name) and hasClickAction()).performClick()

    private fun openFixtureClip() {
        waitFor(hasContentDescription("Number 1, $fixtureClip"))
        rule.onNodeWithContentDescription("Number 1, $fixtureClip").performClick()
    }

    private fun launch(vararg responses: Pair<Int, String>, fontScale: Float = 1f, size: DpSize? = null): StubApi {
        val api = StubApi(*responses)
        rule.setContent {
            val sized = size?.let { DeviceConfigurationOverride.ForcedSize(it) } ?: DeviceConfigurationOverride { it() }
            DeviceConfigurationOverride(DeviceConfigurationOverride.FontScale(fontScale) then sized) { ClprApp(api.client) }
        }
        return api
    }

    private fun waitFor(matcher: SemanticsMatcher, timeoutMillis: Long = 10_000) =
        rule.waitUntilAtLeastOneExists(matcher, timeoutMillis)
}
