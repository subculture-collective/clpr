import XCTest

private let clip = "00000000-0000-4000-8000-000000000001"
private let commentFlag = "00000000-0000-4000-8000-0000000000a1"
private let clipFlag = "00000000-0000-4000-8000-0000000000a2"
private let submission = "00000000-0000-4000-8000-0000000000c1"
private let report = "00000000-0000-4000-8000-0000000000d1"
private let person = "00000000-0000-4000-8000-0000000000e1"
private let moderator = "00000000-0000-4000-8000-0000000000e2"
private let list = "00000000-0000-4000-8000-0000000000f1"
private let topic = "00000000-0000-4000-8000-0000000000f2"
private let otherTopic = "00000000-0000-4000-8000-0000000000f3"
private let item = "00000000-0000-4000-8000-0000000000f4"
private let date = "2026-12-01T12:00:00Z"

@MainActor
final class ModerationUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testAModeratorWorksTheQueues() throws {
        let app = try start("moderator", [
            Stub("POST admin/moderation/\(commentFlag)/approve", 200, "{}"),
            Stub("POST admin/moderation/\(commentFlag)/reject", 200, "{}"),
            Stub("POST admin/moderation/bulk", 200, #"{"processed": 2, "total": 2}"#),
            Stub("POST admin/submissions/\(submission)/reject", 409, #"{"error": "This was already handled."}"#),
            Stub("POST admin/submissions/\(submission)/approve", 200, "{}"),
        ])
        XCTAssertTrue(row(app, "Submissions").waitForExistence(timeout: 10))
        XCTAssertFalse(row(app, "Reports").exists)
        XCTAssertFalse(row(app, "Platform analytics").exists)
        XCTAssertFalse(row(app, "Tags").exists)
        XCTAssertTrue(row(app, "Curated collections").exists)
        capture("moderation as a moderator")
        try audit(app)

        row(app, "Review queue").tap()
        XCTAssertTrue(app.item("Comment · Priority 80").waitForExistence(timeout: 10))
        capture("review queue")
        try audit(app)
        app.buttons["Approve"].firstMatch.tap()
        see(app, "Approved.")
        app.buttons["Reject"].firstMatch.tap()
        type(app, "Reason (optional)", "Unkind")
        capture("reject flagged")
        try audit(app)
        app.navigationBars["Reject comment"].buttons["Reject"].tap()
        see(app, "Rejected and removed.")
        tap(app.buttons["Select"])
        tap(app.buttons["Select all"])
        capture("choosing several")
        try audit(app)
        app.buttons["Reject 2"].tap()
        XCTAssertTrue(app.alerts["Reject 2 items?"].waitForExistence(timeout: 10))
        capture("reject several")
        app.alerts.buttons["Reject and remove"].tap()
        see(app, "2 of 2 items rejected and removed.")
        back(app)

        tap(row(app, "Submissions"))
        XCTAssertTrue(app.item("Submitted fixture").waitForExistence(timeout: 10))
        capture("submissions")
        try audit(app)
        app.item("Submitted fixture").tap()
        XCTAssertTrue(app.buttons["Play clip"].waitForExistence(timeout: 10))
        capture("submission")
        try audit(app)
        app.buttons["Reject"].tap()
        type(app, "Reason", "Not a highlight")
        capture("reject submission")
        app.navigationBars["Reject submission"].buttons["Reject"].tap()
        XCTAssertTrue(app.alerts.staticTexts["This was already handled."].waitForExistence(timeout: 10))
        app.alerts.buttons["OK"].tap()
        app.navigationBars["Reject submission"].buttons["Cancel"].tap()
        tap(app.buttons["Approve"])
        XCTAssertTrue(app.navigationBars["Submissions"].waitForExistence(timeout: 10))
    }

    func testAnAdminLooksAfterPeople() throws {
        let app = try start("admin", [
            Stub("GET admin/reports", 200, #"{"data": [\#(spam)], "meta": {"page": 1, "total": 1, "total_pages": 1}}"#),
            Stub("GET admin/reports/\(report)", 200, #"{"report": \#(spam)}"#),
            Stub("PUT admin/reports/\(report)", 200, "{}"),
            Stub("PUT clips/\(clip)", 200, "{}"),
            Stub(
                "GET admin/moderators", 200,
                #"{"items": [\#(account(moderator, "helper", "moderator"))], "page": 1, "total_pages": 1}"#
            ),
            Stub("POST admin/moderators", 201, "{}"),
            Stub("DELETE admin/moderators/\(moderator)", 200, "{}"),
            Stub("GET moderation/audit-logs", 200, auditLog),
            Stub("PATCH admin/users/\(person)/karma", 200, "{}"),
            Stub("PATCH admin/users/\(person)/role", 200, "{}"),
            Stub("POST admin/users/\(person)/ban", 200, "{}"),
        ])
        XCTAssertTrue(row(app, "Reports").waitForExistence(timeout: 10))
        capture("moderation as an admin")
        try audit(app)

        row(app, "Reports").tap()
        XCTAssertTrue(app.item("Spam, ").waitForExistence(timeout: 10))
        capture("reports")
        try audit(app)
        app.item("Spam, ").tap()
        XCTAssertTrue(app.item("Reported by").waitForExistence(timeout: 10))
        XCTAssertTrue(app.item("Reported comment, Buy my course").exists)
        XCTAssertTrue(app.buttons["Open comments"].exists)
        capture("report")
        try audit(app)
        reveal(app, app.buttons["Dismiss"]).tap()
        XCTAssertTrue(app.alerts["Dismiss this report?"].waitForExistence(timeout: 10))
        capture("dismiss report")
        app.alerts.buttons["Dismiss"].tap()
        see(app, "Report dismissed.")
        back(app)
        back(app)

        tap(row(app, "Clips"))
        tap(app.buttons["All clips"])
        let remove = app.buttons["Remove Native contract fixture"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        capture("clips to remove")
        try audit(app)
        remove.tap()
        XCTAssertTrue(app.navigationBars["Remove clip"].waitForExistence(timeout: 10))
        capture("remove clip")
        try audit(app)
        app.navigationBars["Remove clip"].buttons["Remove"].tap()
        see(app, "Clip removed.")
        back(app)

        tap(row(app, "Moderators"))
        XCTAssertTrue(app.buttons["Revoke Fixture helper"].waitForExistence(timeout: 10))
        capture("moderators")
        try audit(app)
        app.buttons["Revoke Fixture helper"].tap()
        XCTAssertTrue(app.alerts["Revoke moderator access?"].waitForExistence(timeout: 10))
        capture("revoke moderator")
        app.alerts.buttons["Revoke"].tap()
        see(app, "Access revoked.")
        app.buttons["Add moderator"].tap()
        type(app, "Search by username", "fix")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Fixture member")).firstMatch)
        capture("add moderator")
        try audit(app)
        app.navigationBars["Add moderator"].buttons["Add"].tap()
        see(app, "Fixture member is now a moderator.")
        back(app)

        tap(reveal(app, row(app, "Audit logs")))
        XCTAssertTrue(app.item("User banned").waitForExistence(timeout: 10))
        capture("audit log")
        try audit(app)
        back(app)

        tap(reveal(app, row(app, "People")))
        XCTAssertTrue(app.item("Fixture member, ").waitForExistence(timeout: 10))
        capture("people")
        try audit(app)
        app.item("Fixture member, ").tap()
        XCTAssertTrue(app.buttons["Change karma"].waitForExistence(timeout: 10))
        capture("person")
        try audit(app)
        reveal(app, app.buttons["Change karma"]).tap()
        type(app, "Karma", "40")
        app.navigationBars["Change karma"].buttons["Save"].tap()
        see(app, "Saved Fixture member's account.")
        reveal(app, app.buttons["Promote to moderator"]).tap()
        XCTAssertTrue(app.alerts["Promote to moderator?"].waitForExistence(timeout: 10))
        capture("promote")
        app.alerts.buttons["Promote to moderator"].tap()
        see(app, "Fixture member is now a moderator.")
        reveal(app, app.buttons["Ban"]).tap()
        type(app, "Reason", "Spamming every clip")
        capture("ban")
        try audit(app)
        app.navigationBars["Ban Fixture member"].buttons["Ban"].tap()
        see(app, "Saved Fixture member's account.")
    }

    func testAnAdminRunsDiscovery() throws {
        let clips = #"{"clips": [\#(curatedClip)], "has_more": false}"#
        let curated = #"{"id": "\#(list)", "name": "Fixture collection", "is_featured": true, "is_active": true, "clip_count": 1}"#
        let topics = #"{"categories": [{"id": "\#(topic)", "name": "Gaming", "slug": "gaming"}, {"id": "\#(otherTopic)", "name": "Tech", "slug": "tech"}]}"#
        let app = try start("admin", [
            Stub("GET admin/analytics/overview", 200, #"{"total_users": 3, "active_users_daily": null, "total_clips": 132, "clips_added_today": 2, "total_votes": 9, "total_comments": 38}"#),
            Stub("GET admin/analytics/content", 200, #"{"most_popular_games": [{"game_name": "Just Chatting", "clip_count": 41}], "most_popular_creators": [{"creator_name": "Fixture clipper", "view_count": 90}], "trending_tags": null}"#),
            Stub("GET admin/analytics/trends", 200, #"{"data": [{"date": "2026-11-30T00:00:00Z", "value": 4}, {"date": "\#(date)", "value": 7}]}"#),
            Stub("GET admin/discovery-lists", 200, "[\(curated)]"),
            Stub("GET admin/discovery-lists/\(list)", 200, curated),
            Stub("GET admin/discovery-lists/\(list)/clips", 200, clips),
            Stub("POST admin/discovery-lists/\(list)/clips", 200, "{}"),
            Stub("DELETE admin/discovery-lists/\(list)/clips/\(clip)", 200, "{}"),
            Stub("DELETE admin/discovery-lists/\(list)", 200, "{}"),
            Stub("GET admin/countdowns/removals", 200, #"{"data": [{"render_id": "r1", "kind": "countdown", "youtube_video_id": "abc", "edition_date": "2026-11-30", "series_slug": "daily", "clip_id": "\#(clip)", "clip_title": "Excluded fixture", "broadcaster_name": "Fixture channel", "exclusion_reason": "dmca", "exclusion_source": "admin", "excluded_at": "\#(date)", "due_at": "\#(date)"}]}"#),
            Stub("POST admin/countdowns/removals", 200, "{}"),
            Stub("GET admin/countdowns/exclusions", 200, #"{"data": [{"id": "\#(item)", "broadcaster_id": "121059319", "reason": "request", "source": "admin", "created_at": "\#(date)"}]}"#),
            Stub("DELETE admin/countdowns/exclusions/\(item)", 200, "{}"),
            Stub("GET categories", 200, topics),
            Stub("GET clips/\(clip)/topics", 200, #"{"topics": []}"#),
            Stub("PUT admin/clips/\(clip)/topics", 200, "{}"),
            Stub("GET categories/gaming/clips", 200, clips),
            Stub("POST admin/topics/\(topic)/merge", 200, "{}"),
            Stub("GET admin/tags", 200, #"{"tags": [{"id": "\#(item)", "slug": "clutch", "display_name": "Clutch", "lane": "community", "usage_count": 20}]}"#),
            Stub("POST admin/tags/suppressions/\(item)", 200, "{}"),
            Stub("GET admin/tags/blacklist", 200, #"{"data": [{"id": "\#(item)", "pattern": "spam*", "reason": "Adverts"}]}"#),
            Stub("DELETE admin/tags/blacklist/\(item)", 200, "{}"),
            Stub("GET admin/tags/promotion-queue", 200, #"{"items": [{"id": "\#(item)", "tag_slug": "speedrun", "unique_users": 4, "usage_count": 6}], "page": 1, "total": 1, "total_pages": 1}"#),
            Stub("POST admin/tags/promotion-queue/\(item)/approve", 200, "{}"),
        ])
        tap(row(app, "Platform analytics"))
        XCTAssertTrue(app.item("Total users").waitForExistence(timeout: 10))
        capture("analytics")
        try audit(app)
        app.swipeUp()
        app.swipeUp()
        capture("analytics rankings")
        try audit(app, faded: true)
        back(app)

        tap(reveal(app, row(app, "Curated collections")))
        XCTAssertTrue(app.item("Fixture collection, ").waitForExistence(timeout: 10))
        capture("collections")
        try audit(app)
        app.buttons["New collection"].tap()
        XCTAssertTrue(app.navigationBars["New collection"].waitForExistence(timeout: 10))
        capture("new collection")
        try audit(app)
        app.navigationBars["New collection"].buttons["Cancel"].tap()
        app.item("Fixture collection, ").tap()
        XCTAssertTrue(app.buttons["Add clip"].waitForExistence(timeout: 10))
        capture("collection")
        try audit(app)
        app.buttons["Add clip"].tap()
        XCTAssertTrue(app.navigationBars["Add clip"].waitForExistence(timeout: 10))
        tap(app.item("Native contract fixture, "))
        see(app, "Clip added.")
        app.item("Curated fixture, ").swipeLeft()
        tap(app.buttons["Delete"])
        XCTAssertTrue(app.alerts["Remove this clip?"].waitForExistence(timeout: 10))
        capture("remove from collection")
        app.alerts.buttons["Remove"].tap()
        see(app, "Clip removed from the collection.")
        app.buttons["More"].tap()
        tap(app.buttons["Delete collection"])
        XCTAssertTrue(app.alerts["Delete Fixture collection?"].waitForExistence(timeout: 10))
        app.alerts.buttons["Delete"].tap()
        see(app, "Collection deleted.")
        back(app)

        tap(reveal(app, row(app, "Countdowns")))
        XCTAssertTrue(app.buttons["Mark done"].waitForExistence(timeout: 10))
        capture("countdowns")
        try audit(app)
        app.buttons["Mark done"].tap()
        XCTAssertTrue(app.navigationBars["Mark done"].waitForExistence(timeout: 10))
        capture("mark done")
        try audit(app)
        app.navigationBars["Mark done"].buttons["Done"].tap()
        see(app, "Marked done.")
        reveal(app, app.buttons["Lift Broadcaster 121059319"]).tap()
        XCTAssertTrue(app.alerts["Lift this exclusion?"].waitForExistence(timeout: 10))
        app.alerts.buttons["Lift"].tap()
        see(app, "Exclusion lifted.")
        app.navigationBars.buttons["Exclude"].tap()
        XCTAssertTrue(app.navigationBars["Leave out"].waitForExistence(timeout: 10))
        capture("leave out")
        try audit(app)
        app.navigationBars["Leave out"].buttons["Cancel"].tap()
        back(app)

        tap(reveal(app, row(app, "Topics")))
        XCTAssertTrue(app.item("Gaming").waitForExistence(timeout: 10))
        capture("topics")
        try audit(app)
        app.buttons["Correct a clip's topics"].tap()
        tap(app.item("Native contract fixture, "))
        XCTAssertTrue(app.switches["Gaming"].waitForExistence(timeout: 10))
        app.switches["Gaming"].switches.firstMatch.tap()
        capture("clip topics")
        try audit(app)
        app.navigationBars["Clip topics"].buttons["Save"].tap()
        see(app, "Topics saved.")
        tap(app.item("Gaming"))
        XCTAssertTrue(app.item("Curated fixture").waitForExistence(timeout: 10))
        capture("topic")
        try audit(app)
        app.buttons["Merge into"].tap()
        tap(app.buttons["Tech"])
        XCTAssertTrue(app.alerts["Merge Gaming into Tech?"].waitForExistence(timeout: 10))
        capture("merge topics")
        app.alerts.buttons["Merge"].tap()
        see(app, "Merged into Tech.")
        back(app)

        tap(reveal(app, row(app, "Tags")))
        XCTAssertTrue(app.buttons["Hide Clutch"].waitForExistence(timeout: 10))
        capture("tags")
        try audit(app)
        app.buttons["Hide Clutch"].tap()
        type(app, "Reason", "Not wanted")
        app.navigationBars["Hide tag"].buttons["Hide"].tap()
        see(app, "Tag hidden.")
        app.buttons["Blocked patterns"].tap()
        XCTAssertTrue(app.buttons["Delete pattern spam*"].waitForExistence(timeout: 10))
        capture("blocked patterns")
        try audit(app)
        app.buttons["Delete pattern spam*"].tap()
        tap(app.alerts.buttons["Delete"])
        see(app, "Pattern deleted.")
        back(app)

        tap(reveal(app, row(app, "Tag promotion")))
        XCTAssertTrue(app.buttons["Approve speedrun"].waitForExistence(timeout: 10))
        capture("tag promotion")
        try audit(app)
        app.buttons["Approve speedrun"].tap()
        tap(app.alerts.buttons["Approve"])
        see(app, "Tag approved.")
    }

    func testAnAdminRunsOperations() throws {
        let script = #"{"id": "\#(item)", "name": "Fixture script", "sort": "top", "timeframe": "week", "clip_limit": 10, "visibility": "public", "is_active": true, "schedule": "daily", "strategy": "sleeper_hits", "retention_days": 30}"#
        let app = try start("admin", [
            Stub("GET admin/playlist-scripts", 200, #"{"data": [\#(script)]}"#),
            Stub("POST admin/playlist-scripts/\(item)/generate", 409, #"{"error": {"code": "NO_MATCHING_CLIPS", "message": "No clips matched"}}"#),
            Stub("PUT admin/playlist-scripts/\(item)", 200, "{}"),
            Stub("DELETE admin/playlist-scripts/\(item)", 200, "{}"),
            Stub("GET admin/sync/status", 200, #"{"status": "ready", "last_sync_at": "\#(date)"}"#),
            Stub("POST admin/sync/clips", 200, #"{"clips_fetched": 20, "clips_created": 3, "clips_updated": 17, "clips_skipped": 0, "errors": null, "duration_ms": 1500}"#),
            Stub("GET admin/webhooks/dlq", 200, #"{"items": [{"id": "\#(item)", "event_type": "clip.submitted", "payload": "{\"clip\": 1}", "error_message": "The subscriber timed out", "http_status_code": 504, "attempt_count": 5, "moved_to_dlq_at": "\#(date)"}], "pagination": {"page": 1, "total": 1, "total_pages": 1}}"#),
            Stub("POST admin/webhooks/dlq/\(item)/replay", 200, "{}"),
            Stub("DELETE admin/webhooks/dlq/\(item)", 200, "{}"),
        ])
        tap(reveal(app, row(app, "Playlist automation")))
        XCTAssertTrue(app.item("Fixture script, ").waitForExistence(timeout: 10))
        capture("playlist automation")
        try audit(app)
        app.item("Fixture script, ").tap()
        XCTAssertTrue(app.buttons["Make a playlist now"].waitForExistence(timeout: 10))
        capture("script")
        try audit(app)
        app.buttons["Make a playlist now"].tap()
        XCTAssertTrue(app.alerts["Make a playlist now?"].waitForExistence(timeout: 10))
        app.alerts.buttons["Make playlist"].tap()
        see(app, "No clips fit these rules right now.")
        app.buttons["More"].tap()
        tap(app.buttons["Edit"])
        XCTAssertTrue(app.navigationBars["Edit script"].waitForExistence(timeout: 10))
        capture("edit script")
        try audit(app)
        app.swipeUp()
        capture("script filters")
        try audit(app, grows: ["Leave out mature clips", "Top 10K creators only"], faded: true)
        app.navigationBars["Edit script"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Edit script"].waitForNonExistence(timeout: 10))
        app.buttons["More"].tap()
        tap(app.buttons["Delete script"])
        tap(app.sheets.buttons["Delete script"].firstMatch)
        see(app, "Script deleted.")
        back(app)

        tap(reveal(app, row(app, "Sync controls")))
        XCTAssertTrue(app.buttons["Sync now"].waitForExistence(timeout: 10))
        app.buttons["Sync now"].tap()
        XCTAssertTrue(app.alerts["Sync clips now?"].waitForExistence(timeout: 10))
        capture("sync confirmation")
        app.alerts.buttons["Sync"].tap()
        XCTAssertTrue(app.item("Fetched").waitForExistence(timeout: 10))
        capture("sync")
        try audit(app)
        back(app)

        tap(reveal(app, row(app, "Webhook failures")))
        XCTAssertTrue(app.buttons["Replay"].waitForExistence(timeout: 10))
        capture("webhook failures")
        try audit(app)
        app.buttons["View payload"].tap()
        XCTAssertTrue(app.navigationBars["Payload"].waitForExistence(timeout: 10))
        capture("payload")
        try audit(app)
        app.navigationBars["Payload"].buttons["Done"].tap()
        app.buttons["Replay"].tap()
        tap(app.alerts.buttons["Replay"])
        see(app, "Delivered.")
        app.buttons["Delete"].tap()
        tap(app.alerts.buttons["Delete"])
        see(app, "Deleted.")
        back(app)
        XCTAssertTrue(reveal(app, app.item("API reference")).exists)
    }

    private var curatedClip: String {
        #"{"id": "\#(clip)", "twitch_clip_id": "Fixture", "twitch_clip_url": "https://clips.twitch.tv/Fixture", "title": "Curated fixture", "creator_name": "Fixture clipper", "broadcaster_name": "Fixture channel", "view_count": 12, "vote_score": 1, "created_at": "\#(date)", "is_nsfw": false}"#
    }

    private func start(_ role: String, _ answers: [Stub]) throws -> XCUIApplication {
        let me = Accounts.viewer.replacingOccurrences(of: #""user""#, with: "\"\(role)\"")
        let waiting = #"{"data": [{"id": "\#(submission)", "twitch_clip_id": "Fixture", "custom_title": "Submitted fixture", "twitch_clip_url": "https://clips.twitch.tv/Fixture", "broadcaster_name": "Fixture channel", "creator_name": "Fixture clipper", "game_name": "Fixture game", "is_nsfw": false, "submission_reason": "A good moment", "view_count": 12, "duration": 30, "created_at": "\#(date)", "user": {"username": "submitter", "display_name": "Fixture submitter", "karma_points": 4, "role": "user"}}], "meta": {"page": 1, "total": 1, "total_pages": 1}}"#
        let people = #"{"users": [\#(account(person, "member", "user"))], "total": 1, "page": 1, "per_page": 25, "summary": {"signed_in_users": 1, "unclaimed_creators": 0, "staff": 0, "other": 0}}"#
        let flags = #"{"data": [{"id": "\#(commentFlag)", "content_type": "comment", "content_id": "\#(clip)", "priority": 80, "reason": "toxicity", "status": "pending", "report_count": 2, "auto_flagged": true, "confidence_score": 0.92, "content_excerpt": "Not a kind comment", "content_author": "someone", "created_at": "\#(date)", "content_url": "/clip/\#(clip)#comment-\#(clip)"}, {"id": "\#(clipFlag)", "content_type": "clip", "content_id": "\#(clip)", "priority": 20, "reason": "nsfw", "status": "pending", "created_at": "\#(date)"}]}"#
        let app = try launch([
            Stub(try fixture("clips-populated")),
            Stub("GET clips/\(clip)", 200, try fixture("clip-detail")),
            Stub("GET auth/me", 200, me),
            Stub("GET admin/moderation/queue", 200, flags),
            Stub(
                "GET admin/moderation/queue/stats", 200,
                #"{"data": {"total_pending": 2, "total_approved": 5, "total_rejected": 1, "high_priority_count": 1}}"#
            ),
            Stub("GET admin/submissions", 200, waiting),
            Stub("GET admin/users", 200, people),
        ] + answers, account: me)
        tap(app.tabBars.buttons["You"])
        tap(row(app, "Moderation"))
        return app
    }

    private var spam: String {
        #"{"id": "\#(report)", "reportable_type": "comment", "reportable_id": "\#(commentFlag)", "reason": "spam", "description": "Looks like an advert", "status": "pending", "created_at": "\#(date)", "reporter_username": "viewer", "subject": {"user_id": "\#(person)", "username": "someone", "clip_id": "\#(clip)", "clip_title": "Fixture title", "comment": "Buy my course", "is_removed": false}}"#
    }

    private var auditLog: String {
        #"{"logs": [{"id": "\#(report)", "action": "ban_user", "entityType": "user", "actor": {"id": "\#(moderator)", "username": "helper"}, "reason": "Spam", "createdAt": "\#(date)"}], "total": 1, "limit": 50, "offset": 0}"#
    }

    private func account(_ id: String, _ username: String, _ role: String) -> String {
        #"{"id": "\#(id)", "username": "\#(username)", "display_name": "Fixture \#(username)", "role": "\#(role)", "karma_points": 3, "is_banned": false, "created_at": "\#(date)"}"#
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(title), ")).firstMatch
    }

    private func see(_ app: XCUIApplication, _ message: String) {
        XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout: 10), message)
        // The message covers what is under it for a moment.
        XCTAssertTrue(app.staticTexts[message].waitForNonExistence(timeout: 10), message)
    }

    /// Scrolls until `element` can be tapped.
    @discardableResult private func reveal(_ app: XCUIApplication, _ element: XCUIElement) -> XCUIElement {
        for _ in 0..<4 where !(element.exists && element.isHittable) { app.swipeUp() }
        return element
    }

    private func type(_ app: XCUIApplication, _ title: String, _ text: String) {
        // A field that grows with its text is a text view to the system.
        let field = app.textFields[title].waitForExistence(timeout: 5) ? app.textFields[title] : app.textViews[title]
        tap(field)
        app.typeText(text)
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }
}

extension LiveUITests {
    /// Reports and removes a comment that this test writes, so nothing else changes.
    func testModerates() throws {
        let words = "iOS moderation check \(Int.random(in: 1000...9999))"
        let app = signIn(as: "mobile-friend")
        openComments(app)
        let field = app.textFields["Add a comment"].exists ? app.textFields["Add a comment"] : app.textViews["Add a comment"]
        tap(field)
        app.typeText(words)
        app.buttons["Post comment"].tap()
        XCTAssertTrue(app.staticTexts[words].waitForExistence(timeout: 20))

        signIn(as: "mobile-viewer", leaving: app)
        openComments(app)
        newestFirst(app)
        tap(app.buttons["More for Mobile Friend: \(words)"])
        tap(app.buttons["Report"])
        let details = app.textFields["What should we know?"].waitForExistence(timeout: 5)
            ? app.textFields["What should we know?"] : app.textViews["What should we know?"]
        tap(details)
        app.typeText(words)
        app.swipeUp()
        tap(app.buttons["Send report"])
        XCTAssertTrue(app.staticTexts["Report sent. Thank you."].waitForExistence(timeout: 20))

        signIn(as: "mobile-admin", leaving: app)
        tap(row(app, "Moderation"))
        tap(row(app, "Reports"))
        let report = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 30))
        capture("live reports")
        report.tap()
        XCTAssertTrue(app.item("Reported by").waitForExistence(timeout: 20))
        capture("live report")
        tap(app.buttons["Dismiss"])
        tap(app.alerts.buttons["Dismiss"])
        XCTAssertTrue(app.staticTexts["Report dismissed."].waitForExistence(timeout: 20))
        back(app)
        back(app)

        tap(row(app, "People"))
        tap(app.textFields["Search by username or email"])
        app.typeText("mobile-viewer\n")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "@mobile-viewer")).firstMatch)
        XCTAssertTrue(app.buttons["Change karma"].waitForExistence(timeout: 20))
        capture("live person")
        back(app)
        back(app)
        tap(row(app, "Moderators"))
        XCTAssertTrue(app.staticTexts["@mobile-mod"].waitForExistence(timeout: 20) || app.item("Mobile Mod").exists)
        capture("live moderators")
        back(app)
        tap(row(app, "Audit logs"))
        XCTAssertTrue(app.buttons["When: Last 30 days"].waitForExistence(timeout: 20))
        capture("live audit log")
        back(app)
        tap(row(app, "Review queue"))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "pending")).firstMatch.waitForExistence(timeout: 20))
        capture("live queue")

        openComments(app)
        newestFirst(app)
        tap(app.buttons["More for Mobile Friend: \(words)"])
        tap(app.buttons["Remove"])
        XCTAssertTrue(app.alerts["Remove this comment?"].waitForExistence(timeout: 10))
        capture("live remove comment")
        app.alerts.buttons["Remove"].tap()
        XCTAssertTrue(app.staticTexts["Removed by a moderator"].firstMatch.waitForExistence(timeout: 20))
    }

    /// Makes a collection, a blocked pattern and an exclusion, then takes each away again. Never syncs.
    func testRunsDiscovery() throws {
        let stamp = Int.random(in: 100_000...999_999)
        let collection = "iOS check \(stamp)"
        let pattern = "zz-ios-\(stamp)*"
        let broadcaster = "9\(stamp)"
        let app = signIn(as: "mobile-admin")
        tap(row(app, "Moderation"))
        tap(row(app, "Platform analytics"))
        XCTAssertTrue(app.item("Total users").waitForExistence(timeout: 20))
        capture("live analytics")
        back(app)

        tap(lower(app, row(app, "Curated collections")))
        tap(app.buttons["New collection"])
        type(app, "Name", collection)
        app.navigationBars["New collection"].buttons["Create"].tap()
        tap(app.buttons["Add clip"])
        XCTAssertTrue(app.navigationBars["Add clip"].waitForExistence(timeout: 20))
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", ", ")).firstMatch)
        see(app, "Clip added.")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "1 of 200 clips")).firstMatch.waitForExistence(timeout: 20))
        capture("live collection")
        app.buttons["More"].tap()
        tap(app.buttons["Delete collection"])
        tap(app.alerts.buttons["Delete"])
        see(app, "Collection deleted.")
        back(app)

        tap(lower(app, row(app, "Tags")))
        tap(app.buttons["Blocked patterns"])
        tap(app.buttons["Add pattern"])
        type(app, "Pattern", pattern)
        app.navigationBars["Add pattern"].buttons["Add"].tap()
        see(app, "Pattern added.")
        let delete = lower(app, app.buttons["Delete pattern \(pattern)"])
        capture("live blocked pattern")
        tap(delete)
        tap(app.alerts.buttons["Delete"])
        see(app, "Pattern deleted.")
        back(app)

        tap(lower(app, row(app, "Countdowns")))
        tap(app.navigationBars.buttons["Exclude"])
        type(app, "Twitch broadcaster ID", broadcaster)
        app.navigationBars["Leave out"].buttons["Exclude"].tap()
        see(app, "Excluded from countdowns.")
        let lift = lower(app, app.buttons["Lift Broadcaster \(broadcaster)"])
        capture("live countdowns")
        tap(lift)
        tap(app.alerts.buttons["Lift"])
        see(app, "Exclusion lifted.")
        back(app)

        tap(lower(app, row(app, "Sync controls")))
        XCTAssertTrue(app.item("Last sync").waitForExistence(timeout: 20))
        capture("live sync")
        back(app)
        tap(lower(app, row(app, "Webhook failures")))
        let loaded = NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "No failed deliveries", "View payload")
        XCTAssertTrue(app.descendants(matching: .any).matching(loaded).firstMatch.waitForExistence(timeout: 20))
        capture("live webhooks")
    }

    func testHidesModerationFromOtherAccounts() throws {
        let app = signIn(as: "mobile-viewer")
        XCTAssertTrue(app.item("Help and privacy").waitForExistence(timeout: 20))
        XCTAssertFalse(row(app, "Moderation").exists)
    }

    /// Signs out whoever is signed in, then signs in as a seeded account.
    @discardableResult
    private func signIn(as username: String, leaving app: XCUIApplication? = nil) -> XCUIApplication {
        let app = app ?? XCUIApplication()
        app.terminate()
        app.launch()
        tap(app.tabBars.buttons["You"])
        let start = app.buttons["Sign in with Twitch"]
        if !start.waitForExistence(timeout: 5) {
            tap(row(app, "Sign out"))
            tap(app.sheets.buttons["Sign out"].firstMatch)
        }
        tap(start)
        let name = app.textFields["Test account"]
        tap(name)
        let written = name.value as? String ?? ""
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: written.count) + username)
        tap(app.buttons["Use a test account"])
        XCTAssertTrue(app.item("Help and privacy").waitForExistence(timeout: 20))
        return app
    }

    /// Searches for a seeded clip, as the feed's order differs between accounts and visits.
    private func openComments(_ app: XCUIApplication) {
        app.tabBars.buttons["Search"].tap()
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("Sample from YouTube\n")
        tap(app.item("Sample from YouTube, Blender"))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Comments")).firstMatch)
    }

    private func newestFirst(_ app: XCUIApplication) {
        tap(app.buttons["Sort: Best"])
        tap(app.buttons["New"])
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func see(_ app: XCUIApplication, _ message: String) {
        XCTAssertTrue(app.staticTexts[message].waitForExistence(timeout: 20), message)
        // The message covers what is under it for a moment.
        XCTAssertTrue(app.staticTexts[message].waitForNonExistence(timeout: 10), message)
    }

    /// Waits for the screen, then scrolls until `element` can be tapped.
    private func lower(_ app: XCUIApplication, _ element: XCUIElement) -> XCUIElement {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
        return element
    }

    private func type(_ app: XCUIApplication, _ title: String, _ text: String) {
        // A field that grows with its text is a text view to the system.
        let field = app.textFields[title].waitForExistence(timeout: 5) ? app.textFields[title] : app.textViews[title]
        tap(field)
        app.typeText(text)
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }
}
