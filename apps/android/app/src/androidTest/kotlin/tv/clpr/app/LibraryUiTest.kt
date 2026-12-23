package tv.clpr.app

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasStateDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.isNotSelected
import androidx.compose.ui.test.longClick
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"
private const val PLAYLIST = "00000000-0000-4000-8000-000000000002"

class LibraryUiTest : UiTest() {
    private val row = hasContentDescription("Native contract fixture, Fixture channel", substring = true)

    @Test
    fun keepsAClip() {
        val clip = json.parseToJsonElement(fixture("clip-detail")).jsonObject["data"].toString()
        val items = listOf("a" to clip, "b" to clip.replace("Native contract fixture", "Second clip"))
            .joinToString { (id, clip) -> """{"id": "$id", "clip": $clip}""" }
        val api = launch(
            basics() + listOf(
                Stub("POST clips/$CLIP/vote", 200, """{"data": {"vote_score": 4, "user_vote": 1}}"""),
                Stub("POST clips/$CLIP/favorite", 200, "{}"),
                Stub("POST queue", 201, "{}"),
                Stub("GET favorites", 200, fixture("clips-populated")),
                Stub("GET queue", 200, """{"data": {"items": [$items], "total": 2}}"""),
                Stub("DELETE queue/a", 200, "{}"),
                Stub("GET watch-history", 200, """{"history": [], "total": 0}"""),
            ),
            viewer,
        )
        openClip()
        tap(hasContentDescription("Vote up"))
        waitFor(hasContentDescription("Vote up") and hasStateDescription("4 points") and isSelected())
        tap(hasContentDescription("Save clip"))
        waitFor(hasContentDescription("Remove from saved clips"))
        checkAccessibility()
        tap(hasContentDescription("Watch later"))
        waitFor(hasText("Add to playlist"))
        shot("watch later")
        tap(hasText("Add to queue"))
        waitFor(hasText("Added to your queue."))
        assertTrue("""POST queue {"clip_id":"$CLIP","at_end":true}""" in api.sent)
        shot("clip actions")
        back()

        openTab("Library")
        waitFor(rowNamed("Saved clips"))
        shot("library")
        checkAccessibility()
        tap(rowNamed("Saved clips"))
        waitFor(row)
        shot("saved clips")
        checkAccessibility()
        tap(row)
        waitFor(hasText("Watch on Twitch"))
        back()
        waitFor(row)
        back()

        tap(rowNamed("Watch history"))
        waitFor(hasText("Nothing here yet"))
        shot("history empty")
        checkAccessibility()
        back()

        tap(rowNamed("Queue"))
        waitFor(hasText("Play all"))
        shot("queue")
        checkAccessibility()
        rule.onAllNodes(row).onFirst().performTouchInput { longClick() }
        waitFor(hasText("Share clip"))
        shot("clip menu")
        tap(hasText("Save clip"))
        waitFor(hasText("Saved to your library."))
        tap(hasText("Play all"))
        waitFor(hasText("1 of 2", substring = true))
        shot("playing the queue")
        checkAccessibility()
        tapFirst(hasContentDescription("Next clip"))
        waitFor(hasText("2 of 2", substring = true))
        back()

        tap(hasContentDescription("More"))
        tap(hasText("Reorder and remove clips"))
        waitFor(hasText("Done"))
        shot("editing the queue")
        checkAccessibility()
        tapFirst(hasContentDescription("Remove ", substring = true))
        rule.waitUntil(5_000) { "DELETE queue/a" in api.sent }
    }

    @Test
    fun buildsAPlaylist() {
        val mine = fixture("playlist-populated").replace("\"user_id\": \"$PLAYLIST\"", "\"user_id\": \"${viewer.id}\"")
        val friend = """{"id": "$CLIP", "username": "friend", "display_name": "Fixture friend", "avatar_url": null}"""
        launch(
            basics() + listOf(
                Stub("GET playlists", 200, """{"data": null, "meta": {"has_next": false}}"""),
                Stub("POST playlists", 201, """{"data": {"id": "$PLAYLIST", "title": "Public fixture playlist"}}"""),
                Stub("GET playlists/$PLAYLIST", 200, mine),
                Stub("POST playlists/$PLAYLIST/like", 200, "{}"),
                Stub(
                    "GET playlists/$PLAYLIST/collaborators", 200,
                    """{"data": [{"user_id": "$CLIP", "permission": "edit", "user": $friend}]}""",
                ),
            ),
            viewer,
        )
        openTab("Library")
        tap(rowNamed("Playlists"))
        waitFor(hasText("No playlists yet"))
        shot("no playlists")
        checkAccessibility()
        tap(hasContentDescription("New playlist"))
        waitFor(hasSetTextAction() and hasText("Title"))
        rule.onNode(hasSetTextAction() and hasText("Title")).performTextInput("Public fixture playlist")
        shot("new playlist")
        checkAccessibility()
        submit("Create")

        waitFor(row)
        tap(hasContentDescription("Like playlist"))
        waitFor(hasStateDescription("1 like"))
        shot("playlist")
        checkAccessibility()
        tap(hasContentDescription("More"))
        waitFor(hasText("Reorder and remove clips"))
        shot("playlist menu")
        tap(hasText("People"))
        waitFor(hasContentDescription("Fixture friend, @friend, Can edit") or hasText("Fixture friend", substring = true))
        shot("people")
        checkAccessibility()
        back()

        tap(hasContentDescription("More"))
        tap(hasText("Reorder and remove clips"))
        waitFor(hasText("Done"))
        shot("editing a playlist")
        checkAccessibility()
    }

    @Test
    fun makesASmartPlaylist() {
        val rules = """"id": "smart", "name": "Weekly best", "sort": "top", "timeframe": "week", "clip_limit": 20,
            "visibility": "private", "is_active": true, "schedule": "weekly", "retention_days": 30"""
        val made = """, "last_run_at": "2026-11-16T12:00:00Z", "last_generated_playlist_id": "$PLAYLIST""""
        val api = launch(
            basics() + listOf(
                Stub("GET playlist-scripts", 200, """{"data": null}"""),
                Stub("GET playlist-scripts", 200, """{"data": [{$rules}]}"""),
                Stub("GET playlist-scripts", 200, """{"data": [{$rules}]}"""),
                Stub("GET playlist-scripts", 200, """{"data": [{$rules$made}]}"""),
                Stub("POST playlist-scripts", 201, """{"data": {$rules}}"""),
                Stub("POST playlist-scripts/smart/generate", 409, """{"error": "none", "code": "NO_MATCHING_CLIPS"}"""),
                Stub("POST playlist-scripts/smart/generate", 201, """{"data": {"id": "$PLAYLIST", "title": "Weekly best"}}"""),
                Stub("GET playlists/$PLAYLIST", 200, fixture("playlist-populated")),
                Stub("DELETE playlist-scripts/smart", 200, "{}"),
            ),
            viewer,
        )
        openTab("Library")
        tap(rowNamed("Smart playlists"))
        waitFor(hasText("No smart playlists yet"))
        shot("no smart playlists")
        checkAccessibility()
        tap(hasContentDescription("New smart playlist"))
        waitFor(hasSetTextAction() and hasText("Name"))
        rule.onNode(hasSetTextAction() and hasText("Name")).performTextInput("Weekly best")
        shot("new smart playlist")
        checkAccessibility()
        rule.onNode(hasText("How many")).performScrollTo().performClick()
        waitFor(hasText("50"))
        shot("choosing how many")
        tap(hasText("50"))
        rule.onNode(hasText("Create")).performScrollTo()
        shot("new smart playlist, end")
        checkAccessibility()
        tap(hasText("Create"))

        waitFor(hasText("Make a playlist now"))
        assertTrue(api.sent.any { it.startsWith("POST playlist-scripts {\"name\":\"Weekly best\"") && "\"clip_limit\":50" in it })
        checkAccessibility()
        tap(hasText("Make a playlist now"))
        tap(hasText("Make playlist"))
        waitFor(hasText("No clips fit these rules right now."))
        tap(hasText("Make a playlist now"))
        tap(hasText("Make playlist"))
        waitFor(row)
        back()
        waitFor(hasText("Open the latest playlist"))
        shot("smart playlist")
        tap(hasContentDescription("More"))
        tap(hasText("Delete smart playlist"))
        tap(hasText("Delete smart playlist") and hasAnyAncestor(isDialog()))
        waitFor(hasText("Smart playlist deleted."))
        assertTrue("DELETE playlist-scripts/smart" in api.sent)
    }

    @Test
    fun asksToSignInFirst() {
        launch(basics())
        openTab("Library")
        waitFor(hasText("Your clips, kept"))
        shot("library signed out")
        checkAccessibility()
        openTab("Clips")
        openClip()
        tap(hasContentDescription("Vote up"))
        waitFor(hasText("Sign in to vote."))
    }

    /** Keeps a clip in every way there is, finds it in the library, then puts everything back. */
    @Test
    fun keepsAClipLive() {
        launchLive()
        val second = hasContentDescription("Number 2, ", substring = true)
        val up = hasContentDescription("Vote up")
        tap(second, 30_000)
        waitFor(up)
        rule.waitForIdle()
        if (exists(up and isSelected())) tap(up)
        if (exists(hasContentDescription("Remove from saved clips"))) tap(hasContentDescription("Remove from saved clips"))
        waitFor(up and isNotSelected())
        tap(up)
        waitFor(up and isSelected())
        tap(hasContentDescription("Save clip"))
        waitFor(hasText("Saved to your library."))
        tap(hasContentDescription("Watch later"))
        tap(hasText("Add to queue"))
        waitFor(hasText("Added to your queue."))
        tap(hasContentDescription("Watch later"))
        tap(hasText("Add to playlist"))
        tap(hasContentDescription("New playlist"))
        waitFor(hasSetTextAction() and hasText("Title"))
        rule.onNode(hasSetTextAction() and hasText("Title")).performTextInput("Made by a test")
        submit("Create")
        waitFor(hasText("Added to Made by a test."))
        back()

        openTab("Library")
        tap(rowNamed("Saved clips"))
        waitFor(hasClickAction() and hasContentDescription(" point", substring = true))
        shot("live saved clips")
        back()
        tap(rowNamed("Playlists"))
        tap(rowNamed("Made by a test"))
        waitFor(hasText("Play all"))
        shot("live playlist")
        tap(hasContentDescription("More"))
        tap(hasText("Delete playlist"))
        tap(hasText("Delete playlist") and hasAnyAncestor(isDialog()))
        waitFor(hasText("Playlist deleted."))
        back()

        tap(rowNamed("Queue"))
        tap(hasText("Play all"))
        waitFor(hasText("1 of ", substring = true))
        shot("live playing the queue")
        back()
        tap(hasContentDescription("More"))
        tap(hasText("Empty queue"))
        tap(hasText("Empty queue") and hasAnyAncestor(isDialog()))
        waitFor(hasText("Your queue is empty"))

        openTab("Clips")
        tap(second)
        waitFor(up and isSelected())
        tap(hasContentDescription("Remove from saved clips"))
        waitFor(hasContentDescription("Save clip"))
        tap(up)
        waitFor(up and isNotSelected())
    }

    /** Makes a smart playlist and a playlist from it, then deletes both. */
    @Test
    fun makesASmartPlaylistLive() {
        launchLive()
        openTab("Library")
        tap(rowNamed("Smart playlists"))
        tap(hasContentDescription("New smart playlist"))
        waitFor(hasSetTextAction() and hasText("Name"))
        rule.onNode(hasSetTextAction() and hasText("Name")).performTextInput("Rules of a test")
        rule.onNode(hasText("From")).performScrollTo()
        tap(hasText("From"))
        tap(hasText("The last year"))
        submit("Create")
        tap(hasText("Make a playlist now"))
        tap(hasText("Make playlist"))
        waitFor(hasText("Play all"))
        shot("live playlist from rules")
        tap(hasContentDescription("More"))
        tap(hasText("Delete playlist"))
        tap(hasText("Delete playlist") and hasAnyAncestor(isDialog()))
        waitFor(hasText("Playlist deleted."))
        tap(hasContentDescription("More"))
        tap(hasText("Delete smart playlist"))
        tap(hasText("Delete smart playlist") and hasAnyAncestor(isDialog()))
        waitFor(hasText("Smart playlist deleted."))
    }

    private fun basics() = listOf(
        Stub(null, 200, feed()),
        Stub("GET auth/me", 200, VIEWER_JSON),
        Stub("GET clips/$CLIP", 200, fixture("clip-detail")),
        Stub("GET clips/$CLIP/topics", 200, fixture("clip-topics-empty")),
    )

    private fun openClip() = tap(hasContentDescription("Number 1, Native contract fixture", substring = true))

    private fun back() = tap(hasContentDescription("Back"))

    /** The row whose spoken label starts with [title]. */
    private fun rowNamed(title: String) = SemanticsMatcher("row named $title") { node ->
        node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty().any { it.startsWith("$title, ") }
    }

    private fun tapFirst(matcher: SemanticsMatcher) {
        waitFor(matcher)
        rule.onAllNodes(matcher).onFirst().performClick()
    }

    private fun exists(matcher: SemanticsMatcher) = rule.onAllNodes(matcher).fetchSemanticsNodes().isNotEmpty()
}
