import XCTest

@MainActor
final class CommunityUITests: XCTestCase {
    private let clip = "00000000-0000-4000-8000-000000000001"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testOffersSetupToSomeoneNew() throws {
        let app = try launch([
            Stub(feed()),
            Stub("POST auth/test-login", 200, #"{"access_token": "a", "refresh_token": "r", "expires_in": 900}"#),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET recommendations/preferences", 200, #"{"onboarding_completed": false}"#),
            Stub("GET broadcasters/discover", 200, """
            {"data": {"trending": [{"broadcaster_id": "71", "broadcaster_name": "Pilot", "total_clips": 3,
             "latest_clip_thumbnail": null, "twitch_category_name": "Just Chatting"}], "rising": [], "new": []}}
            """),
            Stub("GET categories", 200, """
            {"categories": [{"id": "\(clip)", "name": "Esports", "slug": "esports", "description": "Matches and finals."}]}
            """),
            Stub("GET tags", 200, """
            {"tags": [{"id": "\(clip)", "name": "Funny", "slug": "funny", "lane": null, "display_name": "Funny"}]}
            """),
            Stub("POST broadcasters/71/follow", 200, "{}"),
            Stub("POST recommendations/onboarding", 200, "{}"),
        ])
        tap(app.tabBars.buttons["You"])
        tap(app.buttons["Sign in with Twitch"])
        tap(app.buttons["Use a test account"])
        XCTAssertTrue(app.item("Pilot").waitForExistence(timeout: 20))
        app.item("Pilot").tap()
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
        capture("setup creators")
        try audit(app)

        app.buttons["Continue"].tap()
        tap(app.item("Esports"))
        capture("setup topics")
        try audit(app)

        app.buttons["Continue"].tap()
        tap(app.item("Funny"))
        XCTAssertTrue(app.staticTexts["3 selected"].waitForExistence(timeout: 5))
        capture("setup tags")
        try audit(app)

        app.buttons["Build my feed"].tap()
        XCTAssertTrue(app.buttons["Build my feed"].waitForNonExistence(timeout: 10))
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
            Stub("GET clips/\(clip)/comments", 200, #"{"comments": [], "has_more": false}"#),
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
        tap(app.navigationBars.buttons["More"])
        tap(app.buttons["People"])
        XCTAssertTrue(app.item("Fixture friend").waitForExistence(timeout: 10))
        // Someone who may only look gets no search.
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        capture("collaborators read only")
        try audit(app)
        tap(app.buttons["Done"])
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.buttons["Play all"])
        XCTAssertTrue(app.item("1 of 2").waitForExistence(timeout: 10))
        tap(app.buttons["Turn on shuffle"])
        tap(app.buttons["Turn on loop"])
        XCTAssertTrue(app.buttons["Turn off loop"].waitForExistence(timeout: 5))
        capture("shuffle and loop")
        try audit(app)
        tap(app.buttons["Comments (2)"])
        XCTAssertTrue(app.staticTexts["No comments yet"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.item("1 of 2").waitForExistence(timeout: 10))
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
            "author_karma": 1234}], "has_more": false}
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
        XCTAssertTrue(app.item("Friend").waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "1,234 uppies")).firstMatch.exists)
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        tap(field)
        app.typeText("Nice one")
        tap(app.buttons["Quote"])
        tap(app.buttons["Preview"])
        XCTAssertTrue(app.buttons["Hide preview"].waitForExistence(timeout: 5))
        capture("formatting and preview")
        try audit(app)
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["Comments"])
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "value == %@", "> Nice one")).firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.navigationBars.buttons["Submit a clip"])
        XCTAssertTrue(app.staticTexts["Your recent submissions"].waitForExistence(timeout: 20))
        app.swipeUp()
        capture("recent submissions")
    }
}

