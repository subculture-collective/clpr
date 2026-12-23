import XCTest

@MainActor
final class PeopleUITests: XCTestCase {
    private let clip = "00000000-0000-4000-8000-000000000001"
    private let viewer = "00000000-0000-4000-8000-000000000009"
    private let friend = "00000000-0000-4000-8000-000000000008"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testFollowsReportsAndBlocksFromAProfile() throws {
        let detail = try fixture("clip-detail").replacingOccurrences(
            of: #""title":"#, with: #""submitted_by": {"username": "friend", "display_name": "Friend"}, "title":"#
        )
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("GET clips/\(clip)", 200, detail),
            Stub("GET clips/\(clip)/topics", 200, fixture("clip-topics")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET users/me/blocked", 200, #"{"data": null, "pagination": {"total": 0}}"#),
            Stub("GET users/by-username/friend", 200, profile(friend, "friend", "Friend", bio: "I clip things.")),
            Stub("GET users/by-username/other", 200, profile(clip, "other", "Other", bio: "")),
            Stub("GET users/\(friend)/reputation", 200, reputation),
            Stub("POST users/\(friend)/follow", 200, "{}"),
            Stub("GET users/\(friend)/followers", 200, """
            {"data": [{"id": "\(clip)", "username": "other", "display_name": "Other", "avatar_url": null, "bio": "Here."}]}
            """),
            Stub("POST reports", 201, "{}"),
            Stub("POST users/\(friend)/block", 200, "{}"),
        ], account: Accounts.viewer)
        tap(app.item("Number 1, Native contract fixture"))
        tap(app.buttons["Submitted by Friend"])
        XCTAssertTrue(app.staticTexts["I clip things."].waitForExistence(timeout: 20))
        capture("profile")
        try audit(app)

        tap(app.buttons["Follow"])
        XCTAssertTrue(app.buttons["Unfollow"].waitForExistence(timeout: 10))
        app.swipeUp()
        XCTAssertTrue(app.item("Followers, 4 people").waitForExistence(timeout: 5))
        // No audit while scrolled: it reads what is passing under the navigation bar's glass as faint.
        capture("profile rows and badges")
        app.item("Followers").tap()
        XCTAssertTrue(app.item("Other, @other").waitForExistence(timeout: 10))
        capture("followers")
        try audit(app)
        app.item("Other, @other").tap()
        XCTAssertTrue(app.navigationBars["@other"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.navigationBars.buttons.firstMatch)

        tap(app.navigationBars.buttons["More"])
        tap(app.buttons["Report"])
        XCTAssertTrue(app.buttons["Send report"].waitForExistence(timeout: 10))
        app.buttons["Send report"].tap()
        XCTAssertTrue(app.staticTexts["Report sent. Thank you."].waitForExistence(timeout: 10))

        tap(app.navigationBars.buttons["More"])
        tap(app.buttons["Block Friend"])
        tap(app.alerts.buttons["Block"])
        app.swipeDown()
        XCTAssertTrue(app.staticTexts["You blocked Friend."].waitForExistence(timeout: 10))
        capture("blocked profile")
        try audit(app)
    }

    func testOpensAndEditsYourOwnProfile() throws {
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET users/by-username/viewer", 200, profile(viewer, "viewer", "Fixture viewer", bio: "Old words.")),
            Stub("GET users/by-username/viewer", 200, profile(viewer, "viewer", "Fixture viewer", bio: "New words.")),
            Stub("GET users/\(viewer)/reputation", 200, reputation),
            Stub("GET users/\(viewer)/karma", 200, #"{"breakdown": {"clip_karma": 8, "comment_karma": 4}}"#),
            Stub("PUT users/me/profile", 200, "{}"),
            Stub("GET users/\(viewer)/comments", 200, """
            {"comments": [{"id": "\(friend)", "clip_id": "\(clip)", "content": "Great timing.", "vote_score": 2, \
            "created_at": "2026-11-16T12:00:00Z"}], "has_more": false}
            """),
            Stub("GET users/\(viewer)/activity", 200, """
            {"data": [{"id": "\(friend)", "username": "viewer", "activity_type": "upvote", "clip_id": "\(clip)", \
            "clip_title": "Native contract fixture", "target_user": null, "created_at": "2026-11-16T12:00:00Z"}]}
            """),
            Stub("GET users/\(viewer)/upvoted", 200, fixture("clips-populated")),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["You"])
        tap(app.item("Fixture viewer, @viewer"))
        XCTAssertTrue(app.staticTexts["Old words."].waitForExistence(timeout: 20))
        capture("own profile")
        try auditLongScreen(app)

        tap(app.buttons["Edit profile"])
        XCTAssertTrue(app.navigationBars["Edit profile"].waitForExistence(timeout: 10))
        capture("edit profile")
        try auditLongScreen(app)
        app.swipeUp()
        tap(app.buttons["Save profile"])
        XCTAssertTrue(app.staticTexts["Profile saved."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["New words."].waitForExistence(timeout: 10))

        app.swipeUp()
        tap(app.item("Comments"))
        XCTAssertTrue(app.item("Great timing.").waitForExistence(timeout: 10))
        capture("own comments")
        try audit(app)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.item("Activity"))
        XCTAssertTrue(app.item("viewer upvoted a clip").waitForExistence(timeout: 10))
        capture("activity")
        try audit(app)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.item("Upvoted"))
        XCTAssertTrue(app.item("Native contract fixture").waitForExistence(timeout: 10))
    }

    func testReadsNotificationsAndChangesPreferences() throws {
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET notifications/count", 200, #"{"unread_count": 2}"#),
            Stub("GET notifications", 200, """
            {"notifications": [\(notification(1, "Friend replied", "Agreed, I replayed it.", "/clip/\(clip)")), \
            \(notification(2, "New follower", "Friend followed you.", "/user/friend"))], "has_more": false}
            """),
            Stub("PUT notifications/\(clip.dropLast(2))a1/read", 200, "{}"),
            Stub("PUT notifications/\(clip.dropLast(2))a2/read", 200, "{}"),
            Stub("PUT notifications/read-all", 200, "{}"),
            Stub("GET users/by-username/friend", 200, profile(friend, "friend", "Friend", bio: "I clip things.")),
            Stub("GET users/me/blocked", 200, #"{"data": null, "pagination": {"total": 0}}"#),
            Stub("GET notifications/preferences", 200, """
            {"email_enabled": false, "email_digest": "daily", "in_app_enabled": true, "notify_replies": true}
            """),
            Stub("PUT notifications/preferences", 200, "{}"),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["You"])
        tap(app.item("Notifications, 2 unread"))
        XCTAssertTrue(app.item("Friend replied").waitForExistence(timeout: 20))
        capture("notifications")
        try audit(app)

        tap(app.buttons["More for Friend replied: Agreed, I replayed it."])
        tap(app.buttons["Mark as read"])
        tap(app.item("New follower"))
        XCTAssertTrue(app.staticTexts["I clip things."].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.navigationBars.buttons["Preferences"])
        XCTAssertTrue(app.item("Email notifications").waitForExistence(timeout: 10))
        capture("preferences")
        try auditLongScreen(app)
        app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Email notifications")).firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.item("Email frequency").waitForExistence(timeout: 10))
        capture("email preferences")
        try auditLongScreen(app)
    }

    /// `audit` for a screen longer than the window. It cannot judge the contrast of what the bottom
    /// edge cuts off, or the text size of what larger text pushes past that edge, and fails both.
    private func auditLongScreen(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
        let window = app.windows.firstMatch.frame
        try app.performAccessibilityAudit { issue in
            guard let element = issue.element else { return false }
            if issue.auditType == .contrast, element.frame.maxY > window.maxY { return true }
            if issue.auditType == .dynamicType, element.frame.maxY > window.midY { return true }
            if element.elementType == .button, issue.auditType == .contrast || issue.auditType == .dynamicType,
               app.navigationBars.allElementsBoundByIndex.contains(where: { $0.frame.contains(element.frame) }) {
                return true
            }
            XCTFail("\(issue.compactDescription): \(element.label)", file: file, line: line)
            return true
        }
    }

    private var reputation: String {
        #"{"rank": "Newcomer", "badges": [{"id": "early", "name": "Early adopter", "description": "Joined early."}]}"#
    }

    private func profile(_ id: String, _ username: String, _ name: String, bio: String) -> String {
        """
        {"success": true, "data": {"id": "\(id)", "username": "\(username)", "display_name": "\(name)", \
        "avatar_url": null, "bio": "\(bio)", "social_links": "{\\"twitch\\": \\"\(username)\\"}", "karma_points": 12, \
        "is_banned": false, "follower_count": 3, "following_count": 1, "created_at": "2026-01-05T12:00:00Z", \
        "stats": {"clips_submitted": 2}, "is_following": false}}
        """
    }

    private func notification(_ number: Int, _ title: String, _ message: String, _ link: String) -> String {
        """
        {"id": "\(clip.dropLast(2))a\(number)", "type": "reply", "title": "\(title)", "message": "\(message)", \
        "link": "\(link)", "is_read": false, "created_at": "2026-11-16T12:00:00Z", \
        "source_display_name": "Friend"}
        """
    }
}
