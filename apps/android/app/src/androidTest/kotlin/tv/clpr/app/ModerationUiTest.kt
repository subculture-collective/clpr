package tv.clpr.app

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.onFirst
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import java.util.concurrent.CountDownLatch
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import org.junit.Assert.assertTrue
import org.junit.Test

private const val CLIP = "00000000-0000-4000-8000-000000000001"
private const val COMMENT_FLAG = "00000000-0000-4000-8000-0000000000a1"
private const val CLIP_FLAG = "00000000-0000-4000-8000-0000000000a2"
private const val SUBMISSION = "00000000-0000-4000-8000-0000000000c1"
private const val REPORT = "00000000-0000-4000-8000-0000000000d1"
private const val PERSON = "00000000-0000-4000-8000-0000000000e1"
private const val MODERATOR = "00000000-0000-4000-8000-0000000000e2"
private const val LIST = "00000000-0000-4000-8000-0000000000f1"
private const val TOPIC = "00000000-0000-4000-8000-0000000000f2"
private const val OTHER_TOPIC = "00000000-0000-4000-8000-0000000000f3"
private const val ITEM = "00000000-0000-4000-8000-0000000000f4"
private const val DATE = "2026-12-01T12:00:00Z"

class ModerationUiTest : UiTest() {
    @Test
    fun aModeratorWorksTheQueues() {
        start(
            "moderator",
            Stub("POST admin/moderation/$COMMENT_FLAG/approve", 200, "{}"),
            Stub("POST admin/moderation/$COMMENT_FLAG/reject", 200, "{}"),
            Stub("POST admin/moderation/bulk", 200, """{"processed": 2, "total": 2}"""),
            Stub("POST admin/submissions/$SUBMISSION/reject", 409, """{"error": "This was already handled."}"""),
            Stub("POST admin/submissions/$SUBMISSION/approve", 200, "{}"),
        )
        openSection("Moderation")
        waitFor(rowNamed("Submissions"))
        for (adminsOnly in listOf("Reports", "Platform analytics", "Tags")) {
            assertTrue(rule.onAllNodes(rowNamed(adminsOnly)).fetchSemanticsNodes().isEmpty())
        }
        waitFor(rowNamed("Curated collections"))
        shot("moderation as a moderator")
        checkAccessibility()

        openRow("Review queue")
        waitFor(hasText("Reason: toxicity"))
        shot("review queue")
        checkAccessibility()
        tapFirst("Approve")
        see("Approved.")
        tapFirst("Reject")
        type("Unkind")
        shot("reject flagged")
        checkAccessibility()
        tapInDialog("Reject")
        see("Rejected and removed.")
        tap(hasText("Select"))
        tap(hasText("Select all"))
        shot("choosing several")
        checkAccessibility()
        tap(hasText("Reject 2"))
        waitFor(hasText("Reject 2 items?"))
        shot("reject several")
        tapInDialog("Reject and remove")
        see("2 of 2 items rejected and removed.")
        assertSent("POST admin/moderation/$COMMENT_FLAG/approve")
        assertSent("""POST admin/moderation/$COMMENT_FLAG/reject {"reason":"Unkind"}""")
        assertSent("""POST admin/moderation/bulk {"item_ids":["$COMMENT_FLAG","$CLIP_FLAG"],"action":"reject"}""")
        back()

        openRow("Submissions")
        waitFor(rowNamed("Submitted fixture"))
        shot("submissions")
        checkAccessibility()
        openRow("Submitted fixture")
        waitFor(hasContentDescription("Play", substring = true))
        shot("submission")
        checkAccessibility()
        rule.onNode(hasText("Reject") and hasClickAction()).performScrollTo().performClick()
        type("Not a highlight")
        shot("reject submission")
        tapInDialog("Reject")
        waitFor(hasText("This was already handled."))
        tapInDialog("Back")
        rule.onNode(hasText("Approve") and hasClickAction()).performScrollTo().performClick()
        waitFor(rowNamed("Submitted fixture"))
        assertSent("""POST admin/submissions/$SUBMISSION/reject {"reason":"Not a highlight"}""")
        assertSent("POST admin/submissions/$SUBMISSION/approve")
    }

    /** An answer may come after the moderator has left the screen that asked. */
    @Test
    fun aLateAnswerClosesNothingElse() {
        val answer = CountDownLatch(1)
        start("moderator", Stub("POST admin/submissions/$SUBMISSION/approve", 200, "{}", answer))
        openSection("Moderation")
        openRow("Submissions")
        openRow("Submitted fixture")
        waitFor(hasText("Approve") and hasClickAction())
        rule.onNode(hasText("Approve") and hasClickAction()).performScrollTo().performClick()
        waitFor(hasContentDescription("Working"))
        back()
        waitFor(rowNamed("Submitted fixture"))
        answer.countDown()
        see("Approved.")
        waitFor(rowNamed("Submitted fixture"))
    }

    @Test
    fun anAdminLooksAfterPeople() {
        start(
            "admin",
            Stub("GET admin/reports", 200, """{"data": [$report], "meta": {"page": 1, "total": 1, "total_pages": 1}}"""),
            Stub("GET admin/reports/$REPORT", 200, """{"report": $report}"""),
            Stub("PUT admin/reports/$REPORT", 200, "{}"),
            Stub("PUT clips/$CLIP", 200, "{}"),
            Stub(
                "GET admin/moderators", 200,
                """{"items": [${person(MODERATOR, "helper", "moderator")}], "page": 1, "total_pages": 1}""",
            ),
            Stub("POST admin/moderators", 201, "{}"),
            Stub("DELETE admin/moderators/$MODERATOR", 200, "{}"),
            Stub("GET moderation/audit-logs", 200, auditLog),
            Stub("PATCH admin/users/$PERSON/karma", 200, "{}"),
            Stub("PATCH admin/users/$PERSON/role", 200, "{}"),
            Stub("POST admin/users/$PERSON/ban", 200, "{}"),
        )
        openSection("Moderation")
        waitFor(rowNamed("People"))
        shot("moderation as an admin")
        checkAccessibility()

        openRow("Reports")
        waitFor(rowNamed("Spam"))
        shot("reports")
        checkAccessibility()
        openRow("Spam")
        waitFor(hasText("Reported by"))
        waitFor(hasText("Buy my course"))
        waitFor(hasText("Open comments"))
        shot("report")
        checkAccessibility()
        rule.onNode(hasText("Dismiss") and hasClickAction()).performScrollTo().performClick()
        waitFor(hasText("Dismiss this report?"))
        shot("dismiss report")
        tapInDialog("Dismiss")
        see("Report dismissed.")
        assertSent("""PUT admin/reports/$REPORT {"status":"dismissed","action":"mark_false"}""")
        back()
        back()

        openRow("Clips")
        tap(hasText("All clips"))
        val remove = hasContentDescription("Remove Native contract fixture")
        waitFor(remove)
        shot("clips to remove")
        checkAccessibility()
        tap(remove)
        shot("remove clip")
        checkAccessibility()
        tapInDialog("Remove")
        see("Clip removed.")
        assertSent("""PUT clips/$CLIP {"is_removed":true,"removed_reason":"Removed by a moderator"}""")
        back()

        openRow("Moderators")
        waitFor(hasText("@helper"))
        shot("moderators")
        checkAccessibility()
        tap(hasContentDescription("Revoke Fixture helper"))
        waitFor(hasText("Revoke moderator access?"))
        shot("revoke moderator")
        tapInDialog("Revoke")
        see("Access revoked.")
        tap(hasContentDescription("Add moderator"))
        rule.onNode(hasSetTextAction() and hasText("Search by username")).performTextInput("fix")
        tap(hasText("@member"))
        shot("add moderator")
        checkAccessibility()
        tapInDialog("Add")
        see("Fixture member is now a moderator.")
        assertSent("""DELETE admin/moderators/$MODERATOR {"reason":"Platform moderator access revoked"}""")
        assertSent("""POST admin/moderators {"user_id":"$PERSON"}""")
        back()

        openRow("Audit logs")
        waitFor(hasText("User banned"))
        shot("audit log")
        checkAccessibility()
        back()

        openRow("People")
        waitFor(rowNamed("Fixture member"))
        shot("people")
        checkAccessibility()
        openRow("Fixture member")
        waitFor(hasText("Change karma"))
        shot("person")
        checkAccessibility()
        tapButton("Change karma")
        type("40")
        tapInDialog("Save")
        see("Saved Fixture member's account.")
        tapButton("Promote to moderator")
        waitFor(hasText("Promote to moderator?"))
        shot("promote")
        tapInDialog("Promote to moderator")
        see("Fixture member is now a moderator.")
        tapButton("Ban")
        type("Spamming every clip")
        shot("ban")
        checkAccessibility()
        tapInDialog("Ban")
        see("Saved Fixture member's account.")
        assertSent("""PATCH admin/users/$PERSON/karma {"karma_points":40}""")
        assertSent("""PATCH admin/users/$PERSON/role {"role":"moderator"}""")
        assertSent("""POST admin/users/$PERSON/ban {"reason":"Spamming every clip"}""")
    }

    @Test
    fun anAdminRunsDiscovery() {
        start(
            "admin",
            Stub(
                "GET admin/analytics/overview", 200,
                """{"total_users": 3, "active_users_daily": null, "total_clips": 132, "clips_added_today": 2,
                    "total_votes": 9, "total_comments": 38}""",
            ),
            Stub(
                "GET admin/analytics/content", 200,
                """{"most_popular_games": [{"game_name": "Just Chatting", "clip_count": 41}],
                    "most_popular_creators": [{"creator_name": "Fixture clipper", "view_count": 90}],
                    "trending_tags": null}""",
            ),
            Stub(
                "GET admin/analytics/trends", 200,
                """{"data": [{"date": "2026-11-30T00:00:00Z", "value": 4}, {"date": "$DATE", "value": 7}]}""",
            ),
            Stub("GET admin/discovery-lists", 200, "[$curated]"),
            Stub("GET admin/discovery-lists/$LIST", 200, curated),
            Stub("GET admin/discovery-lists/$LIST/clips", 200, curatedClips),
            Stub("POST admin/discovery-lists/$LIST/clips", 200, "{}"),
            Stub("DELETE admin/discovery-lists/$LIST/clips/$CLIP", 200, "{}"),
            Stub("DELETE admin/discovery-lists/$LIST", 200, "{}"),
            Stub(
                "GET admin/countdowns/removals", 200,
                """{"data": [{"render_id": "r1", "kind": "countdown", "youtube_video_id": "abc",
                    "edition_date": "2026-11-30", "series_slug": "daily", "clip_id": "$CLIP",
                    "clip_title": "Excluded fixture", "broadcaster_name": "Fixture channel",
                    "exclusion_reason": "dmca", "exclusion_source": "admin", "excluded_at": "$DATE",
                    "due_at": "$DATE"}]}""",
            ),
            Stub("POST admin/countdowns/removals", 200, "{}"),
            Stub(
                "GET admin/countdowns/exclusions", 200,
                """{"data": [{"id": "$ITEM", "broadcaster_id": "121059319", "reason": "request", "source": "admin",
                    "created_at": "$DATE"}]}""",
            ),
            Stub("DELETE admin/countdowns/exclusions/$ITEM", 200, "{}"),
            Stub(
                "GET categories", 200,
                """{"categories": [{"id": "$TOPIC", "name": "Gaming", "slug": "gaming"},
                    {"id": "$OTHER_TOPIC", "name": "Tech", "slug": "tech"}]}""",
            ),
            Stub("GET clips/$CLIP/topics", 200, """{"topics": []}"""),
            Stub("PUT admin/clips/$CLIP/topics", 200, "{}"),
            Stub("GET categories/gaming/clips", 200, curatedClips),
            Stub("POST admin/topics/$TOPIC/merge", 200, "{}"),
            Stub(
                "GET admin/tags", 200,
                """{"tags": [{"id": "$ITEM", "slug": "clutch", "display_name": "Clutch", "lane": "community",
                    "usage_count": 20}]}""",
            ),
            Stub("POST admin/tags/suppressions/$ITEM", 200, "{}"),
            Stub("GET admin/tags/blacklist", 200, """{"data": [{"id": "$ITEM", "pattern": "spam*", "reason": "Adverts"}]}"""),
            Stub("DELETE admin/tags/blacklist/$ITEM", 200, "{}"),
            Stub(
                "GET admin/tags/promotion-queue", 200,
                """{"items": [{"id": "$ITEM", "tag_slug": "speedrun", "unique_users": 4, "usage_count": 6}],
                    "page": 1, "total": 1, "total_pages": 1}""",
            ),
            Stub("POST admin/tags/promotion-queue/$ITEM/approve", 200, "{}"),
        )
        openSection("Moderation")
        openRow("Platform analytics")
        waitFor(hasText("Total users"))
        waitFor(hasText("11 in total.", substring = true))
        shot("analytics")
        checkAccessibility()
        rule.onNode(hasText("Trending tags (last 7 days)")).performScrollTo()
        shot("analytics rankings")
        checkAccessibility()
        back()

        openRow("Curated collections")
        waitFor(rowNamed("Fixture collection"))
        shot("collections")
        checkAccessibility()
        tap(hasContentDescription("New collection"))
        waitFor(hasSetTextAction() and hasAnyAncestor(isDialog()))
        shot("new collection")
        checkAccessibility()
        tapInDialog("Back")
        openRow("Fixture collection")
        waitFor(hasText("Add clip"))
        shot("collection")
        checkAccessibility()
        tap(hasText("Add clip"))
        tap(hasContentDescription("Native contract fixture, ", substring = true))
        see("Clip added.")
        tap(hasContentDescription("More"))
        tap(hasText("Reorder or remove clips"))
        shot("reorder collection")
        checkAccessibility()
        tap(hasContentDescription("Remove Curated fixture"))
        waitFor(hasText("Remove this clip?"))
        shot("remove from collection")
        tapInDialog("Remove")
        see("Clip removed from the collection.")
        tap(hasText("Done"))
        tap(hasContentDescription("More"))
        tap(hasText("Delete collection"))
        waitFor(hasText("Delete Fixture collection?"))
        tapInDialog("Delete")
        see("Collection deleted.")
        back()

        openRow("Countdowns")
        val markDone = hasContentDescription("Mark Excluded fixture done")
        waitFor(markDone)
        shot("countdowns")
        checkAccessibility()
        rule.onNode(markDone).performScrollTo().performClick()
        shot("mark done")
        checkAccessibility()
        tapInDialog("Done")
        see("Marked done.")
        val lift = hasContentDescription("Lift Broadcaster 121059319")
        waitFor(lift)
        rule.onNode(lift).performScrollTo().performClick()
        waitFor(hasText("Lift this exclusion?"))
        tapInDialog("Lift")
        see("Exclusion lifted.")
        tap(hasContentDescription("Exclude"))
        waitFor(hasText("Twitch broadcaster ID"))
        shot("leave out")
        checkAccessibility()
        tapInDialog("Back")
        back()

        openRow("Topics")
        waitFor(hasContentDescription("Gaming"))
        shot("topics")
        checkAccessibility()
        tap(hasText("Correct a clip's topics"))
        tap(hasContentDescription("Native contract fixture, ", substring = true))
        tap(hasText("Gaming") and hasAnyAncestor(isDialog()))
        shot("clip topics")
        checkAccessibility()
        tapInDialog("Save")
        see("Topics saved.")
        tap(hasContentDescription("Gaming"))
        tap(hasText("Curated fixture"))
        waitFor(hasText("Split off 1 clip"))
        shot("topic clips")
        checkAccessibility()
        tap(hasContentDescription("Merge into"))
        tap(hasText("Tech"))
        waitFor(hasText("Merge Gaming into Tech?"))
        shot("merge topics")
        tapInDialog("Merge")
        see("Merged into Tech.")
        back()

        openRow("Tags")
        val hide = hasContentDescription("Hide Clutch")
        waitFor(hide)
        shot("tags")
        checkAccessibility()
        tap(hide)
        type("Not wanted")
        tapInDialog("Hide")
        see("Tag hidden.")
        tap(hasText("Blocked patterns"))
        val delete = hasContentDescription("Delete pattern spam*")
        waitFor(delete)
        shot("blocked patterns")
        checkAccessibility()
        tap(delete)
        tapInDialog("Delete")
        see("Pattern deleted.")
        back()

        openRow("Tag promotion")
        val approve = hasContentDescription("Approve speedrun")
        waitFor(approve)
        shot("tag promotion")
        checkAccessibility()
        tap(approve)
        tapInDialog("Approve")
        see("Tag approved.")

        assertSent("""POST admin/discovery-lists/$LIST/clips {"clip_id":"$CLIP"}""")
        assertSent("DELETE admin/discovery-lists/$LIST/clips/$CLIP")
        assertSent("DELETE admin/discovery-lists/$LIST")
        assertSent("""POST admin/countdowns/removals {"render_id":"r1","clip_id":"$CLIP","resolution":"edited"}""")
        assertSent("DELETE admin/countdowns/exclusions/$ITEM")
        assertSent("""PUT admin/clips/$CLIP/topics {"topic_ids":["$TOPIC"]}""")
        assertSent("""POST admin/topics/$TOPIC/merge {"target_topic_id":"$OTHER_TOPIC"}""")
        assertSent("""POST admin/tags/suppressions/$ITEM {"reason":"Not wanted"}""")
        assertSent("DELETE admin/tags/blacklist/$ITEM")
        assertSent("POST admin/tags/promotion-queue/$ITEM/approve")
    }

    @Test
    fun anAdminRunsOperations() {
        val script = """{"id": "$ITEM", "name": "Fixture script", "sort": "top", "timeframe": "week", "clip_limit": 10,
            "visibility": "public", "is_active": true, "schedule": "daily", "strategy": "sleeper_hits",
            "retention_days": 30}"""
        start(
            "admin",
            Stub("GET admin/playlist-scripts", 200, """{"data": [$script]}"""),
            Stub(
                "POST admin/playlist-scripts/$ITEM/generate", 409,
                """{"error": {"code": "NO_MATCHING_CLIPS", "message": "No clips matched"}}""",
            ),
            Stub("PUT admin/playlist-scripts/$ITEM", 200, "{}"),
            Stub("DELETE admin/playlist-scripts/$ITEM", 200, "{}"),
            Stub("GET admin/sync/status", 200, """{"status": "ready", "last_sync_at": "$DATE"}"""),
            Stub(
                "POST admin/sync/clips", 200,
                """{"clips_fetched": 20, "clips_created": 3, "clips_updated": 17, "clips_skipped": 0, "errors": null,
                    "duration_ms": 1500}""",
            ),
            Stub(
                "GET admin/webhooks/dlq", 200,
                """{"items": [{"id": "$ITEM", "event_type": "clip.submitted", "payload": "{\"clip\": 1}",
                    "error_message": "The subscriber timed out", "http_status_code": 504, "attempt_count": 5,
                    "moved_to_dlq_at": "$DATE"}], "pagination": {"page": 1, "total": 1, "total_pages": 1}}""",
            ),
            Stub("POST admin/webhooks/dlq/$ITEM/replay", 200, "{}"),
            Stub("DELETE admin/webhooks/dlq/$ITEM", 200, "{}"),
        )
        openSection("Moderation")
        openRow("Playlist automation")
        waitFor(rowNamed("Fixture script"))
        shot("playlist automation")
        checkAccessibility()
        openRow("Fixture script")
        waitFor(hasText("Make a playlist now"))
        shot("script")
        checkAccessibility()
        tapButton("Make a playlist now")
        waitFor(hasText("Make a playlist now?"))
        tapInDialog("Make playlist")
        see("No clips fit these rules right now.")
        tap(hasContentDescription("More"))
        tap(hasText("Edit"))
        waitFor(hasText("Edit script"))
        shot("edit script")
        checkAccessibility()
        rule.onNode(hasText("Leave out mature clips")).performScrollTo()
        shot("script filters")
        checkAccessibility()
        rule.onNode(hasText("Save") and hasClickAction()).performScrollTo().performClick()
        rule.waitForIdle()
        tap(hasContentDescription("More"))
        tap(hasText("Delete script"))
        waitFor(hasText("Delete Fixture script?"))
        tapInDialog("Delete script")
        see("Script deleted.")
        back()

        openRow("Sync controls")
        waitFor(hasText("Sync now"))
        tapButton("Sync now")
        waitFor(hasText("Sync clips now?"))
        shot("sync confirmation")
        tapInDialog("Sync")
        waitFor(hasText("Fetched"))
        shot("sync")
        checkAccessibility()
        back()

        openRow("Webhook failures")
        val replay = hasContentDescription("Replay clip.submitted")
        waitFor(replay)
        shot("webhook failures")
        checkAccessibility()
        tap(hasContentDescription("View payload of clip.submitted"))
        waitFor(hasText("\"clip\": 1", substring = true))
        shot("payload")
        checkAccessibility()
        tapInDialog("Back")
        tap(replay)
        tapInDialog("Replay")
        see("Delivered.")
        tap(hasContentDescription("Delete clip.submitted"))
        tapInDialog("Delete")
        see("Deleted.")
        back()
        waitFor(rowNamed("API reference"))

        assertTrue(stubs.sent.any { it.startsWith("PUT admin/playlist-scripts/$ITEM ") && "sleeper_hits" in it })
        assertSent("DELETE admin/playlist-scripts/$ITEM")
        assertSent("POST admin/sync/clips {}")
        assertSent("POST admin/webhooks/dlq/$ITEM/replay")
        assertSent("DELETE admin/webhooks/dlq/$ITEM")
    }

    /** Makes a collection, a blocked pattern and an exclusion, then takes each away again. Never syncs. */
    @Test
    fun runsDiscoveryAgainstTheDisposableApi() {
        launchLive("mobile-admin")
        val admin = signedIn("mobile-admin")
        val stamp = System.currentTimeMillis()
        val collection = "Android check $stamp"
        val pattern = "zz-android-$stamp*"
        val broadcaster = "9$stamp"
        try {
            openTab("You")
            openRow("Moderation")
            openRow("Platform analytics")
            waitFor(hasText("Total users"), 30_000)
            shot("live analytics")
            back()

            openRow("Curated collections")
            tap(hasContentDescription("New collection"))
            type(collection)
            tapInDialog("Create")
            waitFor(hasText("Add clip"), 30_000)
            tap(hasText("Add clip"))
            val rows = hasContentDescription(", ", substring = true) and hasClickAction() and hasAnyAncestor(isDialog())
            waitFor(rows, 30_000)
            rule.onAllNodes(rows).onFirst().performClick()
            see("Clip added.")
            waitFor(hasText("1 of 200 clips", substring = true), 30_000)
            shot("live collection")
            tap(hasContentDescription("More"))
            tap(hasText("Delete collection"))
            tapInDialog("Delete")
            see("Collection deleted.")
            back()

            openRow("Tags")
            tap(hasText("Blocked patterns"))
            tap(hasText("Add pattern"), 30_000)
            type(pattern)
            tapInDialog("Add")
            see("Pattern added.")
            val delete = hasContentDescription("Delete pattern $pattern")
            // The list is longer than the screen, and the new pattern sorts to its end.
            rule.waitUntil(30_000) {
                runCatching { rule.onNode(hasScrollToNodeAction()).performScrollToNode(delete) }.isSuccess
            }
            shot("live blocked pattern")
            tap(delete)
            tapInDialog("Delete")
            see("Pattern deleted.")
            back()

            openRow("Countdowns")
            tap(hasContentDescription("Exclude"), 30_000)
            type(broadcaster)
            tapInDialog("Exclude")
            see("Excluded from countdowns.")
            val lift = hasContentDescription("Lift Broadcaster $broadcaster")
            waitFor(lift, 30_000)
            rule.onNode(lift).performScrollTo()
            shot("live countdowns")
            tap(lift)
            tapInDialog("Lift")
            see("Exclusion lifted.")
            back()

            openRow("Sync controls")
            waitFor(hasText("Last sync"), 30_000)
            shot("live sync")
            back()
            openRow("Webhook failures")
            rule.waitUntil(30_000) {
                rule.onAllNodes(hasText("No failed deliveries") or hasText("View payload")).fetchSemanticsNodes().isNotEmpty()
            }
            shot("live webhooks")
        } finally {
            runBlocking {
                runCatching {
                    admin.curatedLists().filter { it.name == collection }
                        .forEach { admin.text(Method.DELETE, "admin/discovery-lists/${it.id}") }
                }
                runCatching {
                    admin.blockedPatterns().filter { it.pattern == pattern }
                        .forEach { admin.text(Method.DELETE, "admin/tags/blacklist/${it.id}") }
                }
                runCatching {
                    admin.countdownExclusions().filter { it.broadcasterId == broadcaster }
                        .forEach { admin.text(Method.DELETE, "admin/countdowns/exclusions/${it.id}") }
                }
            }
        }
    }

    /** Dismisses a report and removes a comment, both made here. */
    @Test
    fun moderatesAgainstTheDisposableApi() {
        launchLive("mobile-admin")
        val friend = signedIn("mobile-friend")
        val reporter = signedIn("mobile-viewer")
        val words = "Android moderation check ${System.currentTimeMillis()}"
        // The feed's order changes from one request to the next, so the comment is found through the moderation list.
        val clip = runBlocking { friend.clips(1).items.first() }
        val comment = runBlocking { friend.postComment(clip.id, words, null) }
        try {
            runBlocking { reporter.report(ReportTarget(ReportTarget.Kind.Comment, comment.id), ReportReason.Spam, words) }
            openTab("You")
            openRow("Moderation")
            openRow("Reports")
            val report = hasContentDescription(words, substring = true)
            waitFor(report, 30_000)
            shot("live reports")
            rule.onNode(report).performClick()
            waitFor(hasText("Reported comment"), 30_000)
            waitFor(hasText("mobile-friend"))
            shot("live report")
            tapButton("Dismiss")
            tapInDialog("Dismiss")
            see("Report dismissed.")
            back()
            back()

            openRow("People")
            val box = hasSetTextAction() and hasText("Search by username or email")
            rule.onNode(box).performTextInput("mobile-viewer")
            rule.onNode(box).performImeAction()
            waitFor(hasContentDescription("@mobile-viewer", substring = true), 30_000)
            shot("live people")
            tap(hasContentDescription("@mobile-viewer", substring = true))
            waitFor(hasText("Change karma"), 30_000)
            shot("live person")
            back()
            back()
            openRow("Moderators")
            waitFor(hasText("@mobile-mod"), 30_000)
            shot("live moderators")
            back()
            openRow("Audit logs")
            waitFor(hasText("When"), 30_000)
            shot("live audit log")
            back()
            openRow("Review queue")
            waitFor(hasText("pending", substring = true), 30_000)
            shot("live queue")
            back()

            openRow("Clips")
            tap(hasText("All clips"))
            val row = hasContentDescription(clip.title, substring = true) and hasClickAction()
            waitFor(row, 30_000)
            rule.onAllNodes(row).onFirst().performClick()
            tap(hasText("Comments", substring = true), 30_000)
            tap(hasContentDescription("Sort: Best"), 30_000)
            tap(hasText("New"))
            tap(hasContentDescription("More for Mobile Friend: $words"), 30_000)
            tap(hasText("Remove"))
            waitFor(hasText("Remove this comment?"))
            shot("live remove comment")
            tapInDialog("Remove")
            waitFor(hasText("Removed by a moderator"), 30_000)
        } finally {
            runCatching { runBlocking { friend.deleteComment(comment.id) } }
        }
    }

    @Test
    fun hidesModerationFromOtherAccountsOnTheDisposableApi() {
        launchLive()
        openTab("You")
        waitFor(rowNamed("Help and privacy"))
        assertTrue(rule.onAllNodes(rowNamed("Moderation")).fetchSemanticsNodes().isEmpty())
    }

    private fun signedIn(username: String): ApiClient {
        val session = Session(ApiClient(OkHttpClient(), BuildConfig.API_BASE_URL.toHttpUrl()))
        runBlocking { session.signIn(session.api.signInAsTestAccount(username)) }
        return session.api
    }

    private lateinit var stubs: StubApi

    private fun start(role: String, vararg answers: Stub): StubApi {
        val account = VIEWER_JSON.replace("\"user\"", "\"$role\"")
        val submission = """{"id": "$SUBMISSION", "twitch_clip_id": "Fixture", "custom_title": "Submitted fixture",
            "twitch_clip_url": "https://clips.twitch.tv/Fixture", "broadcaster_name": "Fixture channel",
            "creator_name": "Fixture clipper", "game_name": "Fixture game", "is_nsfw": false,
            "submission_reason": "A good moment", "view_count": 12, "duration": 30, "created_at": "$DATE",
            "user": {"username": "submitter", "display_name": "Fixture submitter", "karma_points": 4, "role": "user"}}"""
        val people = """{"users": [${person(PERSON, "member", "user")}], "total": 1, "page": 1, "per_page": 25,
            "summary": {"signed_in_users": 1, "unclaimed_creators": 0, "staff": 0, "other": 0}}"""
        stubs = launch(
            listOf(
                Stub(null, 200, fixture("clips-populated")),
                Stub("GET clips/$CLIP", 200, fixture("clip-detail")),
                Stub("GET auth/me", 200, account),
                Stub("GET admin/moderation/queue", 200, """{"data": [$flags]}"""),
                Stub(
                    "GET admin/moderation/queue/stats", 200,
                    """{"data": {"total_pending": 2, "total_approved": 5, "total_rejected": 1,
                        "high_priority_count": 1}}""",
                ),
                Stub(
                    "GET admin/submissions", 200,
                    """{"data": [$submission], "meta": {"page": 1, "total": 1, "total_pages": 1}}""",
                ),
                Stub("GET admin/users", 200, people),
            ) + answers,
            viewer.copy(role = role),
        )
        return stubs
    }

    private val flags = """{"id": "$COMMENT_FLAG", "content_type": "comment", "content_id": "$CLIP", "priority": 80,
        "reason": "toxicity", "status": "pending", "report_count": 2, "auto_flagged": true, "confidence_score": 0.92,
        "content_excerpt": "Not a kind comment", "content_author": "someone", "created_at": "$DATE",
        "content_url": "/clip/$CLIP#comment-$CLIP"},
        {"id": "$CLIP_FLAG", "content_type": "clip", "content_id": "$CLIP", "priority": 20, "reason": "nsfw",
        "status": "pending", "created_at": "$DATE"}"""

    private val report = """{"id": "$REPORT", "reportable_type": "comment", "reportable_id": "$COMMENT_FLAG",
        "reason": "spam", "description": "Looks like an advert", "status": "pending", "created_at": "$DATE",
        "reporter_username": "viewer", "subject": {"user_id": "$PERSON", "username": "someone", "clip_id": "$CLIP",
        "clip_title": "Fixture title", "comment": "Buy my course", "is_removed": false}}"""

    private val auditLog = """{"logs": [{"id": "$REPORT", "action": "ban_user", "entityType": "user",
        "actor": {"id": "$MODERATOR", "username": "helper"}, "reason": "Spam", "createdAt": "$DATE"}],
        "total": 1, "limit": 50, "offset": 0}"""

    private val curated = """{"id": "$LIST", "name": "Fixture collection", "is_featured": true, "is_active": true,
        "clip_count": 1}"""

    private val curatedClips = """{"clips": [{"id": "$CLIP", "twitch_clip_id": "Fixture",
        "twitch_clip_url": "https://clips.twitch.tv/Fixture", "title": "Curated fixture",
        "creator_name": "Fixture clipper", "broadcaster_name": "Fixture channel", "view_count": 12, "vote_score": 1,
        "created_at": "$DATE", "is_nsfw": false}], "has_more": false}"""

    private fun person(id: String, username: String, role: String) =
        """{"id": "$id", "username": "$username", "display_name": "Fixture $username", "role": "$role",
            "karma_points": 3, "is_banned": false, "created_at": "$DATE"}"""

    private fun openSection(name: String) {
        openTab("You")
        openRow(name)
    }

    private fun assertSent(request: String) = assertTrue("$request not in ${stubs.sent}", request in stubs.sent)

    private fun back() = tap(hasContentDescription("Back"))

    private fun rowNamed(title: String) = SemanticsMatcher("row named $title") { node ->
        node.config.getOrNull(SemanticsProperties.ContentDescription).orEmpty().any { it.startsWith("$title, ") }
    }

    /** Waits for a short message, then for it to stop covering the bottom of the screen. */
    @OptIn(ExperimentalTestApi::class)
    private fun see(message: String) {
        waitFor(hasText(message), 30_000)
        rule.waitUntilDoesNotExist(hasText(message), 10_000)
    }

    private fun tapFirst(text: String) {
        waitFor(hasText(text) and hasClickAction())
        rule.onAllNodes(hasText(text) and hasClickAction()).onFirst().performClick()
    }

    private fun tapButton(text: String) {
        waitFor(hasText(text) and hasClickAction())
        rule.onNode(hasText(text) and hasClickAction()).performScrollTo().performClick()
    }

    private fun tapInDialog(text: String) =
        tap((hasText(text) or hasContentDescription(text)) and hasAnyAncestor(isDialog()))

    /** Types into the first box of the dialog. */
    private fun type(text: String) {
        val box = hasSetTextAction() and hasAnyAncestor(isDialog())
        waitFor(box)
        rule.onAllNodes(box).onFirst().performTextInput(text)
    }
}
