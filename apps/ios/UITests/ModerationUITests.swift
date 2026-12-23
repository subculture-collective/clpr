import XCTest

private let clip = "00000000-0000-4000-8000-000000000001"
private let commentFlag = "00000000-0000-4000-8000-0000000000a1"
private let clipFlag = "00000000-0000-4000-8000-0000000000a2"
private let submission = "00000000-0000-4000-8000-0000000000c1"
private let report = "00000000-0000-4000-8000-0000000000d1"
private let person = "00000000-0000-4000-8000-0000000000e1"
private let moderator = "00000000-0000-4000-8000-0000000000e2"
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
            Stub("GET admin/reports/\(report)", 200, #"{"report": \#(spam), "reporter": {"username": "viewer"}}"#),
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
        #"{"id": "\#(report)", "reportable_type": "clip", "reportable_id": "\#(clip)", "reason": "spam", "description": "Looks like an advert", "status": "pending", "created_at": "\#(date)"}"#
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

    private func openComments(_ app: XCUIApplication) {
        app.tabBars.buttons["Clips"].tap()
        if !app.item("Number 1, ").waitForExistence(timeout: 5) { app.tabBars.buttons["Clips"].tap() }
        tap(app.item("Number 1, "))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Comments")).firstMatch)
    }

    private func newestFirst(_ app: XCUIApplication) {
        tap(app.buttons["Sort, Best"])
        tap(app.buttons["New"])
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }
}
