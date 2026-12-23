package tv.clpr.app

import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.isOff
import androidx.compose.ui.test.isOn
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"
private const val FRIEND = "00000000-0000-4000-8000-000000000008"

class PeopleUiTest : UiTest() {
    private fun profile(id: String, username: String, name: String, bio: String) =
        """{"success": true, "data": {"id": "$id", "username": "$username", "display_name": "$name",
        "avatar_url": null, "bio": "$bio", "social_links": "{\"twitch\": \"$username\"}", "karma_points": 12,
        "is_banned": false, "follower_count": 3, "following_count": 1, "created_at": "2026-01-05T12:00:00Z",
        "stats": {"clips_submitted": 2}, "is_following": false}}"""

    private val reputation =
        """{"rank": "Newcomer", "badges": [{"id": "early", "name": "Early adopter", "description": "Joined early."}]}"""

    private fun note(number: Int, title: String, message: String, link: String) =
        """{"id": "00000000-0000-4000-8000-0000000000a$number", "type": "reply", "title": "$title",
        "message": "$message", "link": "$link", "is_read": false, "created_at": "2026-11-16T12:00:00Z",
        "source_display_name": "Friend"}"""

    private fun feed() = listOf(
        Stub(null, 200, fixture("clips-populated")),
        Stub("GET auth/me", 200, VIEWER_JSON),
    )

    private fun press(label: String) {
        val button = hasContentDescription(label) and hasClickAction()
        waitFor(button)
        rule.onNode(button).performScrollTo().performClick()
    }

    private fun scrollTap(text: String) {
        val button = hasText(text) and hasClickAction()
        waitFor(button)
        rule.onNode(button).performScrollTo().performClick()
    }

    @Test
    fun followsReportsAndBlocksFromAProfile() {
        val detail = fixture("clip-detail").replace(
            "\"title\":", "\"submitted_by\": {\"username\": \"friend\", \"display_name\": \"Friend\"}, \"title\":",
        )
        val api = launch(
            feed() + listOf(
                Stub("GET clips/$CLIP", 200, detail),
                Stub("GET clips/$CLIP/topics", 200, fixture("clip-topics")),
                Stub("GET users/me/blocked", 200, """{"data": null, "pagination": {"total": 0}}"""),
                Stub("GET users/by-username/friend", 200, profile(FRIEND, "friend", "Friend", "I clip things.")),
                Stub("GET users/by-username/other", 200, profile(CLIP, "other", "Other", "")),
                Stub("GET users/$FRIEND/reputation", 200, reputation),
                Stub("POST users/$FRIEND/follow", 200, "{}"),
                Stub(
                    "GET users/$FRIEND/followers", 200,
                    """{"data": [{"id": "$CLIP", "username": "other", "display_name": "Other", "avatar_url": null,
                    "bio": "Here."}]}""",
                ),
                Stub("POST reports", 201, "{}"),
                Stub("POST users/$FRIEND/block", 200, "{}"),
            ),
            viewer,
        )
        tap(hasContentDescription("Number 1, Native contract fixture", substring = true))
        scrollTap("Submitted by Friend")
        waitFor(hasText("I clip things."))
        waitFor(hasText("Early adopter", substring = true))
        checkAccessibility()
        shot("profile")

        scrollTap("Follow")
        waitFor(hasText("Unfollow"))
        assertTrue("POST users/$FRIEND/follow" in api.sent)
        press("Followers, 4 people")
        waitFor(hasText("Other"))
        checkAccessibility()
        shot("followers")
        tap(hasText("Other"))
        waitFor(hasText("@other") and isHeading())
        tap(hasContentDescription("Back"))
        tap(hasContentDescription("Back"))

        tap(hasContentDescription("More"))
        tap(hasText("Report"))
        waitFor(hasText("Send report"))
        rule.onNode(hasText("Send report")).performScrollTo().performClick()
        waitFor(hasText("Report sent. Thank you."))

        tap(hasContentDescription("More"))
        tap(hasText("Block Friend"))
        waitFor(hasText("Block Friend?"))
        tap(hasText("Block"))
        waitFor(hasText("You blocked Friend."))
        checkAccessibility()
        shot("blocked profile")
        assertTrue("POST users/$FRIEND/block" in api.sent)
    }

    @Test
    fun opensAndEditsYourOwnProfile() {
        val api = launch(
            feed() + listOf(
                Stub("GET users/by-username/viewer", 200, profile(viewer.id, "viewer", "Fixture viewer", "Old words.")),
                Stub("GET users/by-username/viewer", 200, profile(viewer.id, "viewer", "Fixture viewer", "New words.")),
                Stub("GET users/${viewer.id}/reputation", 200, reputation),
                Stub("GET users/${viewer.id}/karma", 200, """{"breakdown": {"clip_karma": 8, "comment_karma": 4}}"""),
                Stub("PUT users/me/profile", 200, "{}"),
                Stub(
                    "GET users/${viewer.id}/comments", 200,
                    """{"comments": [{"id": "$FRIEND", "clip_id": "$CLIP", "content": "Great timing.",
                    "vote_score": 2, "created_at": "2026-11-16T12:00:00Z"}], "has_more": false}""",
                ),
                Stub(
                    "GET users/${viewer.id}/activity", 200,
                    """{"data": [{"id": "$FRIEND", "username": "viewer", "activity_type": "upvote", "clip_id": "$CLIP",
                    "clip_title": "Native contract fixture", "target_user": null,
                    "created_at": "2026-11-16T12:00:00Z"}]}""",
                ),
                Stub("GET users/${viewer.id}/upvoted", 200, fixture("clips-populated")),
            ),
            viewer,
        )
        openTab("You")
        tap(hasText("@viewer"))
        waitFor(hasText("Old words."))
        waitFor(hasText("8 from clips", substring = true))
        checkAccessibility()
        shot("own profile")

        scrollTap("Edit profile")
        waitFor(hasText("Save profile"))
        checkAccessibility()
        shot("edit profile")
        rule.onNode(hasText("Save profile")).performScrollTo().performClick()
        waitFor(hasText("New words."))
        // Dismissed, so it doesn't cover the rows below.
        tap(hasText("Profile saved."))
        assertTrue("PUT users/me/profile {\"display_name\":\"Fixture viewer\",\"bio\":\"Old words.\"}" in api.sent)
        // The links didn't change, so they weren't sent.
        assertTrue(api.sent.none { it.startsWith("PUT users/me/social-links") })

        press("Comments")
        waitFor(hasText("Great timing."))
        checkAccessibility()
        shot("own comments")
        tap(hasContentDescription("Back"))
        press("Activity")
        waitFor(hasText("viewer upvoted a clip"))
        checkAccessibility()
        shot("activity")
        tap(hasContentDescription("Back"))
        press("Upvoted")
        waitFor(hasContentDescription("Native contract fixture", substring = true))
    }

    @Test
    fun readsNotificationsAndChangesPreferences() {
        val api = launch(
            feed() + listOf(
                Stub("GET notifications/count", 200, """{"unread_count": 2}"""),
                Stub(
                    "GET notifications", 200,
                    """{"notifications": [${note(1, "Friend replied", "Agreed, I replayed it.", "/clip/$CLIP")},
                    ${note(2, "New follower", "Friend followed you.", "/user/friend")}], "has_more": false}""",
                ),
                Stub("PUT notifications/00000000-0000-4000-8000-0000000000a1/read", 200, "{}"),
                Stub("PUT notifications/00000000-0000-4000-8000-0000000000a2/read", 200, "{}"),
                Stub("GET users/by-username/friend", 200, profile(FRIEND, "friend", "Friend", "I clip things.")),
                Stub("GET users/me/blocked", 200, """{"data": null, "pagination": {"total": 0}}"""),
                Stub(
                    "GET notifications/preferences", 200,
                    """{"email_enabled": false, "email_digest": "daily", "in_app_enabled": true}""",
                ),
                Stub("PUT notifications/preferences", 200, "{}"),
            ),
            viewer,
        )
        openTab("You")
        press("Notifications, 2 unread")
        waitFor(hasText("Friend replied"))
        checkAccessibility()
        shot("notifications")

        tap(hasContentDescription("More for Friend replied: Agreed, I replayed it."))
        tap(hasText("Mark as read"))
        waitFor(hasStateDescription("1 unread notifications"))
        tap(hasText("New follower"))
        waitFor(hasText("I clip things."))
        tap(hasContentDescription("Back"))

        tap(hasContentDescription("More"))
        tap(hasText("Preferences"))
        val email = hasText("Email notifications") and isToggleable()
        waitFor(email)
        checkAccessibility()
        shot("preferences")
        rule.onNode(email).performClick()
        waitFor(hasText("Email frequency"))
        checkAccessibility()
        shot("email preferences")
        assertTrue(
            "PUT notifications/preferences " +
                "{\"email_enabled\":true,\"email_digest\":\"daily\",\"in_app_enabled\":true}" in api.sent,
        )
    }

    @Test
    fun followsAndSavesAPreferenceLive() {
        launchLive()
        openTab("You")
        tap(hasText("@mobile-viewer"), 30_000)
        press("Following, 1 person")
        tap(hasText("Mobile Friend"), 30_000)
        // Unfollow and follow again, so the account ends as it began.
        scrollTap("Unfollow")
        scrollTap("Follow")
        waitFor(hasText("Unfollow"), 30_000)
        shot("live profile")
        openTab("You")
        val notifications = hasContentDescription("Notifications", substring = true) and hasClickAction()
        waitFor(notifications, 30_000)
        rule.onNode(notifications).performClick()
        waitFor(hasText("Mobile Friend replied to your comment"), 30_000)
        shot("live notifications")
        tap(hasContentDescription("More"))
        tap(hasText("Preferences"))
        // Turned on and off again, so the account ends as it began.
        val marketing = hasText("Marketing and product emails") and isToggleable()
        waitFor(marketing, 30_000)
        rule.onNode(marketing).performScrollTo().performClick()
        waitFor(marketing and isOn(), 30_000)
        rule.onNode(marketing).performClick()
        waitFor(marketing and isOff(), 30_000)
    }
}
