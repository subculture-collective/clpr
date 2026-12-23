package tv.clpr.app

import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"
private const val PLAYLIST = "00000000-0000-4000-8000-000000000002"

class CommunityUiTest : UiTest() {
    @Test
    fun offersSetupToSomeoneNew() {
        val api = launch(
            listOf(
                Stub(null, 200, feed()),
                Stub("POST auth/test-login", 200, fixture("auth-session")),
                Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET recommendations/preferences", 200, """{"onboarding_completed": false}"""),
                Stub(
                    "GET broadcasters/discover", 200,
                    """{"data": {"trending": [{"broadcaster_id": "71", "broadcaster_name": "Pilot", "total_clips": 3,
                    "latest_clip_thumbnail": null, "twitch_category_name": "Just Chatting"}],
                    "rising": [], "new": []}}""",
                ),
                Stub(
                    "GET categories", 200,
                    """{"categories": [{"id": "$CLIP", "name": "Esports", "slug": "esports",
                    "description": "Matches and finals."}]}""",
                ),
                Stub(
                    "GET tags", 200,
                    """{"tags": [{"id": "$CLIP", "name": "Funny", "slug": "funny", "lane": null,
                    "display_name": "Funny"}]}""",
                ),
                Stub("POST broadcasters/71/follow", 200, "{}"),
                Stub("POST recommendations/onboarding", 200, "{}"),
            ),
        )
        openTab("You")
        tap(hasText("Sign in with Twitch"))
        rule.onNode(hasText("Use a test account")).performScrollTo().performClick()
        tap(hasText("Pilot"))
        waitFor(hasText("1 selected"))
        checkAccessibility()
        shot("setup-creators")

        tap(hasText("Continue"))
        tap(hasText("Esports"))
        checkAccessibility()
        shot("setup-topics")

        tap(hasText("Continue"))
        tap(hasText("Funny"))
        waitFor(hasText("3 selected"))
        checkAccessibility()
        shot("setup-tags")

        tap(hasText("Build my feed"))
        rule.waitUntil(10_000) { api.sent.any { it.startsWith("POST recommendations/onboarding") } }
        assertTrue(api.sent.contains("POST broadcasters/71/follow"))
        assertTrue(
            api.sent.contains(
                """POST recommendations/onboarding {"followed_creators":["71"],"preferred_topics":["esports"],"preferred_tags":["$CLIP"]}""",
            ),
        )
    }

    /** Sends the queue to a playlist, looks at a playlist someone else shares, then plays the queue on a loop. */
    @Test
    fun savesPlaysAndSharesTheQueue() {
        val clip = json.parseToJsonElement(fixture("clip-detail")).jsonObject["data"].toString()
            .replace("\"comment_count\":0", "\"comment_count\":2")
        val items = listOf("a" to clip, "b" to clip.replace("Native contract fixture", "Second clip"))
            .joinToString { (id, clip) -> """{"id": "$id", "clip": $clip}""" }
        val playlist = fixture("playlist-populated")
            .replace("\"bookmark_count\": 0", "\"bookmark_count\": 4, \"script_id\": \"weekly\"")
            .replace("\"like_count\": 0", "\"like_count\": 2, \"current_user_permission\": \"view\"")
        val friend = """{"id": "$CLIP", "username": "friend", "display_name": "Fixture friend", "avatar_url": null}"""
        val api = launch(
            listOf(
                Stub(null, 200, feed()),
                Stub("GET auth/me", 200, VIEWER_JSON),
                Stub("GET queue", 200, """{"data": {"items": [$items], "total": 2}}"""),
                Stub("GET watch-history", 200, """{"history": [], "total": 0}"""),
                Stub("POST queue/convert-to-playlist", 201, """{"data": {"id": "$PLAYLIST", "title": "Saved night"}}"""),
                Stub("GET playlists/$PLAYLIST", 200, playlist),
                Stub(
                    "GET playlists/$PLAYLIST/collaborators", 200,
                    """{"data": [{"user_id": "$CLIP", "permission": "edit", "user": $friend}]}""",
                ),
                Stub("GET clips/$CLIP/comments", 200, """{"comments": [], "has_more": false}"""),
                Stub("GET users/me/blocked", 200, """{"data": null, "pagination": {"total": 0}}"""),
            ),
            viewer,
        )
        openTab("Library")
        openRow("Queue")
        waitFor(hasText("Play all"))
        tap(hasContentDescription("More"))
        tap(hasText("Save as a playlist"))
        waitFor(hasSetTextAction() and hasText("Title"))
        rule.onNode(hasSetTextAction() and hasText("Title")).performTextInput("Saved night")
        rule.onNode(hasSetTextAction() and hasText("Description (optional)")).performTextInput("For later")
        rule.onNode(hasText("Only clips you haven't played", substring = true)).performScrollTo().performClick()
        checkAccessibility()
        shot("save queue")
        submit("Save")
        waitFor(hasText("Auto-updated"))
        waitFor(hasText("created", substring = true))
        checkAccessibility()
        shot("playlist badges")
        assertTrue(
            api.sent.toString(),
            "POST queue/convert-to-playlist {\"title\":\"Saved night\",\"description\":\"For later\"," +
                "\"only_unplayed\":true,\"clear_queue\":false}" in api.sent,
        )
        tap(hasContentDescription("More"))
        tap(hasText("People"))
        waitFor(hasText("Fixture friend", substring = true))
        // Someone who may only look gets no search and no menu.
        rule.onNode(hasSetTextAction()).assertDoesNotExist()
        checkAccessibility()
        shot("collaborators, read only")
        tap(hasContentDescription("Back"))
        tap(hasContentDescription("Back"))

        tap(hasText("Play all"))
        waitFor(hasText("1 of 2", substring = true))
        tap(hasContentDescription("Turn on shuffle"))
        tap(hasContentDescription("Turn on loop"))
        waitFor(hasContentDescription("Turn off loop"))
        checkAccessibility()
        shot("shuffle and loop")
        rule.onNode(hasText("Comments (2)")).performScrollTo().performClick()
        waitFor(hasText("No comments yet"))
        tap(hasContentDescription("Back"))
        waitFor(hasText("1 of 2", substring = true))
    }

    /** Your own scores, a comment with formatting and a draft, unread notifications and recent submissions. */
    @Test
    fun showsYourStandingAndKeepsADraft() {
        val api = launch(
            listOf(
                Stub(null, 200, feed()),
                Stub("GET auth/me", 200, VIEWER_JSON),
                Stub(
                    "GET users/by-username/viewer", 200,
                    """{"data": {"id": "${viewer.id}", "username": "viewer", "display_name": "Fixture viewer",
                    "karma_points": 12, "is_banned": false, "follower_count": 0, "following_count": 0,
                    "created_at": "2026-01-05T12:00:00Z", "stats": {"clips_submitted": 2}, "is_following": false}}""",
                ),
                Stub(
                    "GET users/${viewer.id}/reputation", 200,
                    """{"rank": "Member", "badges": null, "trust_score": 72, "engagement_score": 340,
                    "stats": {"total_comments": 15, "total_votes_cast": 120, "total_clips_submitted": 2}}""",
                ),
                Stub("GET notifications/count", 200, """{"unread_count": 2}"""),
                Stub("GET notifications", 200, """{"notifications": [], "has_more": false}"""),
                Stub("GET clips/$CLIP", 200, fixture("clip-detail")),
                Stub("GET clips/$CLIP/topics", 200, fixture("clip-topics-empty")),
                Stub("GET users/me/blocked", 200, """{"data": null, "pagination": {"total": 0}}"""),
                Stub(
                    "GET clips/$CLIP/comments", 200,
                    """{"comments": [{"id": "c1", "clip_id": "$CLIP", "user_id": "$CLIP", "content": "Great timing.",
                    "vote_score": 1, "reply_count": 0, "is_edited": false, "is_removed": false,
                    "created_at": "2026-11-16T12:00:00Z", "author_username": "friend",
                    "author_display_name": "Friend", "author_karma": 1234}], "has_more": false}""",
                ),
                Stub(
                    "GET submissions", 200,
                    """{"meta": {"page": 1, "total_pages": 1}, "data": [{"id": "00000000-0000-4000-8000-000000000022",
                    "custom_title": "An old play", "status": "pending", "created_at": "2026-12-01T10:00:00Z"}]}""",
                ),
            ),
            viewer,
        )
        openTab("You")
        tap(hasText("@viewer"))
        rule.waitUntil(10_000) { rule.onAllNodes(hasText("Trust score: 72")).fetchSemanticsNodes().isNotEmpty() }
        rule.onNode(hasText("Submissions: 2")).performScrollTo()
        checkAccessibility()
        shot("reputation")
        tap(hasContentDescription("Back"))

        openRow("Notifications")
        waitFor(hasText("Unread (2)"))
        checkAccessibility()
        shot("unread filter")
        tap(hasContentDescription("Back"))

        openTab("Clips")
        tap(hasContentDescription("Number 1, Native contract fixture", substring = true))
        tap(hasText("Comments"))
        waitFor(hasText("1,234 uppies", substring = true))
        rule.onNode(hasSetTextAction()).performClick()
        rule.onNode(hasSetTextAction()).performTextInput("Nice one")
        tap(hasText("Quote"))
        tap(hasText("Preview"))
        waitFor(hasContentDescription("Preview"))
        checkAccessibility()
        shot("formatting and preview")
        tap(hasContentDescription("Back"))
        tap(hasText("Comments"))
        waitFor(hasText("> Nice one"))
        tap(hasContentDescription("Back"))
        tap(hasContentDescription("Back"))

        tap(hasContentDescription("Submit a clip"))
        waitFor(hasText("Your recent submissions"))
        rule.onNode(hasText("My submissions")).performScrollTo()
        checkAccessibility()
        shot("recent submissions")
        assertTrue(api.sent.any { it.startsWith("GET submissions") })
    }
}
