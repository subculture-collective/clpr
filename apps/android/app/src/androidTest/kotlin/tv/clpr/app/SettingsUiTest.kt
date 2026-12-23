package tv.clpr.app

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import java.nio.ByteBuffer
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertTrue
import org.junit.Test

private const val SECRET = "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"
private const val PIXEL = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
private const val SETTINGS = """{"settings": {"profile_visibility": "public", "show_karma_publicly": true}}"""
private const val OFF = """{"enabled": false, "backup_codes_remaining": 0, "required": false}"""
private const val ON = """{"enabled": true, "enrolled_at": "2026-12-22T10:00:00Z", "backup_codes_remaining": 10,
    "required": false}"""

class SettingsUiTest : UiTest() {
    private val account = listOf(
        Stub(null, 200, fixture("clips-populated")),
        Stub("GET auth/me", 200, VIEWER_JSON),
        Stub("GET users/me/settings", 200, SETTINGS),
    )

    private fun press(text: String) {
        val button = hasText(text) and hasClickAction()
        waitFor(button)
        rule.onNode(button).performScrollTo().performClick()
    }

    private fun type(label: String, text: String) {
        val field = hasText(label) and hasSetTextAction()
        waitFor(field)
        rule.onNode(field).performScrollTo().performTextInput(text)
    }

    private fun openSettings() {
        openTab("You")
        openRow("Settings")
        waitFor(hasText("Who can see your profile"))
    }

    @Test
    fun changesSettingsAndSignsOutEverywhere() {
        val api = launch(
            account.filterNot { it.route == "GET auth/me" } + listOf(
                Stub("GET auth/me", 200, VIEWER_JSON.replace("{\"id\"", "{\"twitch_id\": \"42\", \"id\"")),
                Stub("GET users/me/countdowns", 200, """{"data": {"excluded": false, "featured": true}}"""),
                Stub("GET users/me/countdowns/placements", 200, """{"data": []}"""),
                Stub("PUT users/me/settings", 200, "{}"),
                Stub("POST auth/logout-all", 200, "{}"),
            ),
            viewer.copy(twitchId = "42"),
        )
        openSettings()
        press("Only you")
        rule.onNode(hasText("Show uppies on your profile")).performScrollTo().performClick()
        checkAccessibility()
        shot("settings")
        openRow("Your clips in countdowns")
        waitFor(hasText("Leave my clips out"))
        rule.onNode(hasContentDescription("Back")).performClick()
        openRow("Delete account")
        waitFor(hasText("Email a deletion request"))
        checkAccessibility()
        shot("delete account")
        rule.onNode(hasContentDescription("Back")).performClick()
        openRow("Sign out everywhere")
        waitFor(hasText("Sign out everywhere?"))
        checkAccessibility()
        rule.onNode(hasText("Sign out") and hasClickAction()).performClick()
        waitFor(hasText("Signed out everywhere."))
        assertTrue(
            api.sent.toString(),
            "PUT users/me/settings {\"profile_visibility\":\"private\",\"show_karma_publicly\":false}" in api.sent,
        )
        assertTrue(api.sent.toString(), "POST auth/logout-all" in api.sent)
    }

    @Test
    fun turnsOnTwoStepSignIn() {
        val api = launch(
            account + listOf(
                Stub("GET auth/mfa/status", 200, OFF),
                Stub("GET auth/mfa/status", 200, ON),
                Stub(
                    "POST auth/mfa/enroll", 200,
                    """{"secret": "$SECRET", "qr_code_url": "data:image/png;base64,$PIXEL",
                    "backup_codes": ["AAAA1111", "BBBB2222"]}""",
                ),
                Stub("POST auth/mfa/verify-enrollment", 400, """{"error": "Invalid MFA code"}"""),
                Stub("POST auth/mfa/verify-enrollment", 200, "{}"),
                Stub(
                    "GET auth/mfa/trusted-devices", 200,
                    """{"devices": [{"id": 4, "device_name": "Firefox on Linux",
                    "trusted_at": "2026-12-01T10:00:00Z", "expires_at": "2027-01-01T10:00:00Z"}]}""",
                ),
            ),
            viewer,
        )
        openSettings()
        openRow("Two-step sign-in")
        waitFor(hasText("Turn on two-step sign-in"))
        checkAccessibility()
        shot("two-step off")
        press("Turn on two-step sign-in")
        waitFor(hasText(SECRET))
        checkAccessibility()
        type("Code to turn on", "111111")
        press("Turn on")
        waitFor(hasText("That code isn't right. Check it and try again."))
        press("Turn on")
        // The field was emptied, so nothing happens until there is a new code.
        type("Code to turn on", "222222")
        press("Turn on")
        waitFor(hasText("Firefox on Linux"))
        checkAccessibility()
        shot("two-step on")
        assertTrue(api.sent.toString(), "POST auth/mfa/verify-enrollment {\"code\":\"222222\"}" in api.sent)
    }

    @Test
    fun showsStatisticsAndSavesInterests() {
        val api = launch(
            account + listOf(
                Stub("GET users/me/stats", 404, """{"error": "user statistics not found"}"""),
                Stub(
                    "GET users/00000000-0000-4000-8000-000000000009/reputation", 200,
                    """{"karma_points": 1200, "rank": "Member", "trust_score": 5, "engagement_score": 0,
                    "badges": [{"id": "early", "name": "Early adopter", "description": "Joined early", "icon": "⭐"}]}""",
                ),
                Stub("GET categories", 200, """{"categories": [{"id": "1", "name": "Big plays", "slug": "big-plays"}]}"""),
                Stub("GET tags", 200, """{"tags": [{"id": "00000000-0000-4000-8000-000000000041", "name": "funny", "slug": "funny", "display_name": "Funny"}]}"""),
                Stub(
                    "GET recommendations/preferences", 200,
                    """{"preferred_topics": ["big-plays"], "preferred_tags": [], "onboarding_completed": true}""",
                ),
                Stub("PUT recommendations/preferences", 200, "{}"),
            ),
            viewer,
        )
        openTab("You")
        openRow("Your statistics")
        waitFor(hasContentDescription("Member", substring = true) or hasText("Member", substring = true))
        waitFor(hasText("No statistics yet", substring = true))
        checkAccessibility()
        shot("statistics")
        rule.onNode(hasContentDescription("Back")).performClick()
        openRow("Settings")
        openRow("Your interests")
        press("Funny")
        checkAccessibility()
        shot("interests")
        press("Save")
        waitFor(hasText("Who can see your profile"))
        assertTrue(
            api.sent.toString(),
            "PUT recommendations/preferences {\"preferred_topics\":[\"big-plays\"],\"preferred_tags\":[\"00000000-0000-4000-8000-000000000041\"]}" in api.sent,
        )
    }

    /** Uses the second test account, and leaves two-step sign-in off again. */
    @Test
    fun twoStepSignInLive() {
        val session = launchLive("mobile-friend")
        var secret: String? = null
        try {
            openSettings()
            openRow("Two-step sign-in")
            tap(hasText("Turn on two-step sign-in"), 30_000)
            val key = SemanticsMatcher("shows a setup key") { node ->
                node.config.getOrNull(SemanticsProperties.Text).orEmpty().any { Regex("[A-Z2-7]{32}").matches(it.text) }
            }
            waitFor(key, 30_000)
            secret = rule.onNode(key).fetchSemanticsNode().config[SemanticsProperties.Text].first().text
            type("Code to turn on", totp(secret))
            press("Turn on")
            waitFor(hasText("Two-step sign-in is on", substring = true), 30_000)
            type("Code to turn off", totp(secret))
            press("Turn off")
            waitFor(hasText("Turn on two-step sign-in"), 30_000)
        } finally {
            val used = secret
            runBlocking { if (used != null && session.api.mfaStatus().enabled) session.api.turnOffTwoStep(totp(used)) }
        }
    }

    /** The six digits an authenticator app would show now (RFC 6238). */
    private fun totp(secret: String): String {
        var buffer = 0
        var bits = 0
        val key = java.io.ByteArrayOutputStream()
        secret.forEach {
            buffer = (buffer shl 5) or "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".indexOf(it)
            bits += 5
            if (bits >= 8) {
                bits -= 8
                key.write(buffer shr bits)
            }
        }
        val mac = Mac.getInstance("HmacSHA1").apply { init(SecretKeySpec(key.toByteArray(), "HmacSHA1")) }
        val hash = mac.doFinal(ByteBuffer.allocate(8).putLong(System.currentTimeMillis() / 30_000).array())
        val number = ByteBuffer.wrap(hash, hash.last().toInt() and 0xf, 4).int and 0x7fffffff
        return "%06d".format(number % 1_000_000)
    }
}
