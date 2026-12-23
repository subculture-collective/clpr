import XCTest

@MainActor
final class CommunityUITests: XCTestCase {
    private let clip = "00000000-0000-4000-8000-000000000001"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// Sends the queue to a playlist, looks at a playlist someone else shares, then plays the queue on a loop.
    func testSavesPlaysAndSharesTheQueue() throws {
        let playlist = "00000000-0000-4000-8000-000000000002"
        let detail = try fixture("clip-detail")
        let data = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(detail.utf8)) as? [String: Any])["data"]
        let one = String(decoding: try JSONSerialization.data(withJSONObject: XCTUnwrap(data)), as: UTF8.self)
            .replacingOccurrences(of: #""comment_count":0"#, with: #""comment_count":2"#)
        let items = zip(["3", "4"], [one, one.replacingOccurrences(of: "Native contract fixture", with: "Second clip")])
            .map { #"{"id": "00000000-0000-4000-8000-00000000000\#($0)", "clip": \#($1)}"# }
        let shared = try fixture("playlist-populated")
            .replacingOccurrences(of: #""bookmark_count": 0"#, with: #""bookmark_count": 4, "script_id": "\#(clip)""#)
            .replacingOccurrences(of: #""like_count": 0"#, with: #""like_count": 2, "current_user_permission": "view""#)
        let person = #"{"id": "\#(clip)", "username": "friend", "display_name": "Fixture friend"}"#
        let app = try launch([
            Stub(feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET queue", 200, #"{"data": {"items": [\#(items.joined(separator: ","))]}}"#),
            Stub("GET watch-history", 200, #"{"history": [], "total": 0}"#),
            Stub("POST queue/convert-to-playlist", 201, #"{"data": {"id": "\#(playlist)", "title": "Saved night"}}"#),
            Stub("GET playlists/\(playlist)", 200, shared),
            Stub("GET playlists/\(playlist)/collaborators", 200,
                 #"{"data": [{"user_id": "\#(clip)", "permission": "edit", "user": \#(person)}]}"#),
            Stub("GET clips/\(clip)/comments", 200, #"{"comments": [], "next_cursor": 0, "has_more": false}"#),
            Stub("GET users/me/blocked", 200, #"{"data": null, "pagination": {"total": 0}}"#),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["Library"])
        tap(app.item("Queue"))
        tap(app.navigationBars.buttons["More"])
        tap(app.buttons["Save as a playlist"])
        let title = app.textFields.matching(NSPredicate(format: "placeholderValue == 'Title' OR label == 'Title'"))
        tap(title.firstMatch)
        app.typeText("Saved night")
        capture("save queue")
        try audit(app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Auto-updated"].waitForExistence(timeout: 20))
        capture("playlist badges")
        try audit(app)
        XCTAssertTrue(app.item("Public").exists)
        // The queue underneath has a menu of its own.
        tap(app.navigationBars["Public fixture playlist"].buttons["More"])
        tap(app.buttons["People"])
        XCTAssertTrue(app.item("Fixture friend").waitForExistence(timeout: 10))
        // Someone who may only look gets no search.
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        capture("collaborators read only")
        try audit(app)
        tap(app.buttons["Close"])
        // The new playlist's clips open. The queue underneath has a row with the same name.
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Native contract fixture'"))
        tap(try XCTUnwrap(rows.allElementsBoundByIndex.first(where: \.isHittable), "No clip on the new playlist"))
        XCTAssertTrue(app.item("1 of 1").waitForExistence(timeout: 10), "A clip on the new playlist did not open")
        app.navigationBars["Public fixture playlist"].buttons.firstMatch.tap()
        tap(app.buttons["Done"])

        tap(app.buttons["Play all"])
        XCTAssertTrue(app.item("1 of 2").waitForExistence(timeout: 10))
        tap(app.buttons["Turn on shuffle"])
        tap(app.buttons["Turn on loop"])
        XCTAssertTrue(app.buttons["Turn off loop"].waitForExistence(timeout: 5), "Loop did not turn on")
        // The audit can outlast the countdown, which would move to the next clip under the test.
        tap(app.buttons["Turn off autoplay"])
        capture("shuffle and loop")
        try audit(app)
        tap(app.buttons["Comments (2)"])
        XCTAssertTrue(app.staticTexts["No comments yet"].waitForExistence(timeout: 10), "No comments screen")
        capture("comments from playback")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.item("1 of 2").waitForExistence(timeout: 10), "Playback moved while comments were open")
        tap(app.buttons["Open clip page"])
        XCTAssertTrue(app.buttons["Open clip page"].waitForNonExistence(timeout: 10), "No clip page")
        capture("clip page from playback")
        tap(app.buttons["Comments (2)"])
        XCTAssertTrue(app.staticTexts["No comments yet"].waitForExistence(timeout: 10), "No comments from the clip page")
    }

    /// Your own scores, a comment with formatting and a draft, unread notifications and recent submissions.
    func testShowsYourStandingAndKeepsADraft() throws {
        let viewer = "00000000-0000-4000-8000-000000000009"
        let app = try launch([
            Stub(feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET users/by-username/viewer", 200, """
            {"data": {"id": "\(viewer)", "username": "viewer", "display_name": "Fixture viewer", "karma_points": 12, \
            "is_banned": false, "follower_count": 0, "following_count": 0, "created_at": "2026-01-05T12:00:00Z", \
            "stats": {"clips_submitted": 2}, "is_following": false}}
            """),
            Stub("GET users/\(viewer)/reputation", 200, """
            {"rank": "Member", "badges": null, "trust_score": 72, "engagement_score": 340, \
            "stats": {"total_comments": 15, "total_votes_cast": 120, "total_clips_submitted": 2}}
            """),
            Stub("GET notifications/count", 200, #"{"unread_count": 2}"#),
            Stub("GET notifications", 200, #"{"notifications": [], "has_more": false}"#),
            Stub("GET clips/\(clip)", 200, fixture("clip-detail")),
            Stub("GET clips/\(clip)/topics", 200, fixture("clip-topics-empty")),
            Stub("GET users/me/blocked", 200, #"{"data": null, "pagination": {"total": 0}}"#),
            Stub("GET clips/\(clip)/comments", 200, """
            {"comments": [{"id": "\(clip)", "clip_id": "\(clip)", "user_id": "\(clip)", "content": "Great timing.", \
            "vote_score": 1, "reply_count": 0, "is_edited": false, "is_removed": false, \
            "created_at": "2026-11-16T12:00:00Z", "author_username": "friend", "author_display_name": "Friend", \
            "author_karma": 1234}], "next_cursor": 1, "has_more": false}
            """),
            Stub("GET submissions", 200, """
            {"meta": {"page": 1, "total_pages": 1}, "data": [{"id": "00000000-0000-4000-8000-000000000022", \
            "custom_title": "An old play", "status": "pending", "created_at": "2026-12-01T10:00:00Z"}]}
            """),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["You"])
        tap(app.item("@viewer"))
        XCTAssertTrue(app.staticTexts["Trust score: 72"].waitForExistence(timeout: 20))
        app.swipeUp()
        XCTAssertTrue(app.staticTexts["Submissions: 2"].waitForExistence(timeout: 5))
        capture("reputation")
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.item("Notifications"))
        XCTAssertTrue(app.buttons["Unread (2)"].waitForExistence(timeout: 10))
        capture("unread filter")
        try audit(app)
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.tabBars.buttons["Clips"])
        tap(app.item("Number 1, Native contract fixture"))
        tap(app.buttons["Comments"])
        XCTAssertTrue(app.item("Friend").waitForExistence(timeout: 20), "No comment")
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "1,234 uppies")).firstMatch.waitForExistence(timeout: 5), "No uppies beside the name")
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        tap(field)
        app.typeText("Nice one")
        tap(app.buttons["Quote"])
        tap(app.buttons["Preview"])
        XCTAssertTrue(app.buttons["Hide preview"].waitForExistence(timeout: 5), "No preview")
        capture("formatting and preview")
        try audit(app)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Comments"])
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "value == %@", "> Nice one")).firstMatch.waitForExistence(timeout: 10), "The draft is gone")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.navigationBars.buttons["Submit a clip"])
        XCTAssertTrue(app.staticTexts["Your recent submissions"].waitForExistence(timeout: 20))
        app.swipeUp()
        capture("recent submissions")
    }
}

