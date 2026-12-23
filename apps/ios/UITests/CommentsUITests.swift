import XCTest

@MainActor
final class CommentsUITests: XCTestCase {
    private let clip = "00000000-0000-4000-8000-000000000001"
    private let friendComment = "00000000-0000-4000-8000-0000000000c1"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testReadsWritesAndReportsComments() throws {
        let app = try launch([
            Stub(feed()),
            Stub("GET clips/\(clip)", 200, fixture("clip-detail")),
            Stub("GET clips/\(clip)/topics", 200, fixture("clip-topics")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET users/me/blocked", 200, #"{"data": null, "pagination": {"total": 0}}"#),
            Stub("GET clips/\(clip)/comments", 200, thread),
            Stub("POST comments/\(friendComment)/vote", 200, "{}"),
            Stub("POST clips/\(clip)/comments", 201, comment(9, "viewer", "Fixture viewer", "Watching it again.")),
            Stub("POST reports", 201, "{}"),
            Stub("POST users/00000000-0000-4000-8000-000000000008/block", 200, "{}"),
        ], account: Accounts.viewer)
        tap(app.item("Number 1, Native contract fixture"))
        tap(app.buttons["Comments"])
        XCTAssertTrue(app.staticTexts["Quoted line"].waitForExistence(timeout: 20))
        capture("comments")
        try audit(app)

        tap(app.buttons["Upvote"].firstMatch)
        XCTAssertTrue(app.staticTexts["Score 3"].waitForExistence(timeout: 5))
        tap(app.buttons["Reply"].firstMatch)
        XCTAssertTrue(app.staticTexts["Replying to Friend"].waitForExistence(timeout: 5))
        app.typeText("Watching it again.")
        capture("replying")
        // A short drag puts the keyboard away: the audit reads the comments behind it as hard to see.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        try audit(app)
        app.buttons["Post comment"].tap()
        XCTAssertTrue(app.staticTexts["Watching it again."].waitForExistence(timeout: 10))

        tap(app.item("More for Friend: "))
        tap(app.buttons["Report"])
        XCTAssertTrue(app.buttons["Send report"].waitForExistence(timeout: 10))
        capture("report")
        try audit(app)
        app.buttons["Send report"].tap()
        XCTAssertTrue(app.staticTexts["Report sent. Thank you."].waitForExistence(timeout: 10))

        tap(app.item("More for Friend: "))
        tap(app.buttons["Block Friend"])
        tap(app.alerts.buttons["Block"])
        XCTAssertTrue(app.staticTexts["You blocked Friend."].firstMatch.waitForExistence(timeout: 10))
        capture("blocked in thread")
        try audit(app)
    }

    /// The app has the page, so the browser stays closed.
    func testOpensALinkToAClipInTheApp() throws {
        let linked = comment(1, "friend", "Friend", "[That clip](https://clpr.tv/clip/\(clip))")
        let app = try launch([
            Stub(feed()),
            Stub("GET clips/\(clip)", 200, fixture("clip-detail")),
            Stub("GET clips/\(clip)/topics", 200, fixture("clip-topics")),
            Stub("GET clips/\(clip)/comments", 200, #"{"comments": [\#(linked)], "has_more": false, "next_cursor": 1}"#),
        ])
        tap(app.item("Number 1, Native contract fixture"))
        tap(app.buttons["Comments"])
        tap(app.links["That clip"])
        XCTAssertTrue(app.buttons["Watch on Twitch"].waitForExistence(timeout: 10))
        capture("linked clip")
        try audit(app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Comments"].waitForExistence(timeout: 5))
    }

    /// Signing in from a report carries on to the report.
    func testAsksToSignInBeforeReportingAndThenCarriesOn() throws {
        let app = try launch([
            Stub(feed()),
            Stub("GET clips/\(clip)", 200, fixture("clip-detail")),
            Stub("GET clips/\(clip)/topics", 200, fixture("clip-topics")),
            Stub("POST auth/twitch/callback", 200, fixture("auth-session")),
            Stub("GET auth/me", 200, Accounts.viewer),
        ])
        tap(app.item("Number 1, Native contract fixture"))
        let report = app.buttons["Report this clip"]
        XCTAssertTrue(report.waitForExistence(timeout: 10))
        app.swipeUp()
        report.tap()
        tap(app.buttons["Continue with Twitch"])
        XCTAssertTrue(app.buttons["Send report"].waitForExistence(timeout: 10))
    }

    func testListsAndUnblocksBlockedPeople() throws {
        let app = try launch([
            Stub(feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET users/me/blocked", 200, """
            {"data": [{"id": "00000000-0000-4000-8000-000000000008", "username": "friend", "display_name": "Friend", \
            "avatar_url": null}], "pagination": {"total": 1}}
            """),
            Stub("DELETE users/00000000-0000-4000-8000-000000000008/block", 200, "{}"),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["You"])
        tap(app.item("Blocked users"))
        XCTAssertTrue(app.buttons["Unblock Friend"].waitForExistence(timeout: 10))
        capture("blocked users")
        try audit(app)
        app.buttons["Unblock Friend"].tap()
        XCTAssertTrue(app.buttons["Block Friend"].waitForExistence(timeout: 10))
    }

    private var thread: String {
        let deep = comment(5, "viewer", "Fixture viewer", "Five deep")
        let four = comment(4, "friend", "Friend", "Four deep", replies: deep)
        let three = comment(3, "viewer", "Fixture viewer", "Three deep", replies: four)
        let two = comment(2, "friend", "Friend", "Two deep", replies: three)
        let reply = comment(6, "viewer", "Fixture viewer", "Agreed, I replayed it four times.", replies: two)
        let first = comment(
            1, "friend", "Friend",
            "The timing on this is **perfect**. See [the rules](https://clpr.tv/community-rules).\\n\\n> Quoted line\\n\\n- one\\n- two",
            replies: reply
        )
        return #"{"comments": [\#(first)], "has_more": false, "next_cursor": 1}"#
    }

    private func comment(_ number: Int, _ username: String, _ name: String, _ content: String, replies: String = "") -> String {
        """
        {"id": "00000000-0000-4000-8000-0000000000c\(number)", \
        "user_id": "00000000-0000-4000-8000-00000000000\(username == "viewer" ? 9 : 8)", "content": "\(content)", \
        "vote_score": 2, "is_edited": false, "is_removed": false, "created_at": "2026-11-16T12:00:00Z", \
        "author_username": "\(username)", "author_display_name": "\(name)", "author_avatar_url": null, \
        "reply_count": \(replies.isEmpty ? 0 : 1), "replies": [\(replies)]}
        """
    }
}
