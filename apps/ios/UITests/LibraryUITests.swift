import XCTest

@MainActor
final class LibraryUITests: XCTestCase {
    private let clip = "00000000-0000-4000-8000-000000000001"
    private let playlist = "00000000-0000-4000-8000-000000000002"
    private let row = "Native contract fixture, Fixture channel"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testKeepsAClip() throws {
        let items = try ["3", "4"].map { #"{"id": "00000000-0000-4000-8000-00000000000\#($0)", "clip": \#(try clipJSON())}"# }
        let app = try launch(basics() + [
            Stub("POST clips/\(clip)/vote", 200, #"{"data": {"vote_score": 4, "user_vote": 1}}"#),
            Stub("POST clips/\(clip)/favorite", 200, "{}"),
            Stub("POST queue", 201, "{}"),
            Stub("GET favorites", 200, fixture("clips-populated")),
            Stub("GET queue", 200, #"{"data": {"items": [\#(items.joined(separator: ","))]}}"#),
            Stub("GET watch-history", 200, #"{"history": [], "total": 0}"#),
        ], account: Accounts.viewer)
        tap(app.item("Number 1, Native contract fixture"))
        tap(app.buttons["Vote up"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "value == '4 points'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Vote up"].isSelected)
        tap(app.buttons["Save clip"])
        XCTAssertTrue(app.buttons["Remove from saved clips"].waitForExistence(timeout: 10))
        // The message covers a link for a moment.
        XCTAssertTrue(app.staticTexts["Saved to your library."].waitForNonExistence(timeout: 10))
        try audit(app)
        tap(app.buttons["Watch later"])
        tap(app.buttons["Add to queue"])
        XCTAssertTrue(app.staticTexts["Added to your queue."].waitForExistence(timeout: 10))
        capture("clip actions")

        app.navigationBars.buttons.firstMatch.tap()
        tap(app.tabBars.buttons["Library"])
        XCTAssertTrue(app.item("Saved clips").waitForExistence(timeout: 10))
        capture("library")
        try audit(app)
        app.item("Saved clips").tap()
        XCTAssertTrue(app.item(row).waitForExistence(timeout: 10))
        capture("saved clips")
        app.item(row).tap()
        XCTAssertTrue(app.buttons["Watch on Twitch"].waitForExistence(timeout: 10) || app.links["Watch on Twitch"].exists)
        back(app)
        XCTAssertTrue(app.item(row).waitForExistence(timeout: 10))
        back(app)
        tap(app.item("Watch history"))
        XCTAssertTrue(app.staticTexts["Nothing here yet"].waitForExistence(timeout: 10))
        capture("history empty")
        try audit(app)
        back(app)
        tap(app.item("Queue"))
        XCTAssertTrue(app.item(row).waitForExistence(timeout: 10))
        capture("queue")
        try audit(app)
        app.buttons["Play all"].tap()
        XCTAssertTrue(app.item("1 of 2").waitForExistence(timeout: 10))
        capture("playing the queue")
        try audit(app)
        app.buttons["Next clip"].tap()
        XCTAssertTrue(app.item("2 of 2").waitForExistence(timeout: 10))
    }

    func testBuildsAPlaylist() throws {
        let mine = try fixture("playlist-populated")
            .replacingOccurrences(of: #""user_id": "\#(playlist)""#, with: #""user_id": "00000000-0000-4000-8000-000000000009""#)
        let person = #"{"id": "\#(clip)", "username": "friend", "display_name": "Fixture friend"}"#
        let app = try launch(basics() + [
            Stub("GET playlists", 200, #"{"data": null, "meta": {"has_next": false}}"#),
            Stub("POST playlists", 201, #"{"data": {"id": "\#(playlist)", "title": "Public fixture playlist"}}"#),
            Stub("GET playlists/\(playlist)", 200, mine),
            Stub("POST playlists/\(playlist)/clips", 200, "{}"),
            Stub("POST playlists/\(playlist)/like", 200, "{}"),
            Stub("GET playlists/\(playlist)/collaborators", 200, #"{"data": [{"user_id": "\#(clip)", "permission": "edit", "user": \#(person)}]}"#),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["Library"])
        tap(app.item("Playlists"))
        XCTAssertTrue(app.staticTexts["No playlists yet"].waitForExistence(timeout: 10))
        capture("no playlists")
        try audit(app)
        app.buttons["New playlist"].tap()
        let title = app.textFields["Title"]
        tap(title)
        title.typeText("Public fixture playlist")
        capture("new playlist")
        try audit(app)
        app.buttons["Create"].tap()

        XCTAssertTrue(app.item(row.components(separatedBy: ",")[0]).waitForExistence(timeout: 10))
        tap(app.buttons["Like playlist"])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "value == '1 like'")).firstMatch.waitForExistence(timeout: 10))
        capture("playlist")
        try audit(app)
        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Reorder and remove clips"].waitForExistence(timeout: 10))
        capture("playlist menu")
        app.buttons["People"].tap()
        XCTAssertTrue(app.item("Fixture friend, @friend, Can edit").waitForExistence(timeout: 10))
        capture("people")
        try audit(app)
        app.buttons["Close"].tap()

        tap(app.buttons["More"])
        tap(app.buttons["Reorder and remove clips"])
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 10))
        capture("editing a playlist")
    }

    func testMakesASmartPlaylist() throws {
        let rules = #""id": "\#(clip)", "name": "Weekly best", "sort": "top", "timeframe": "week", "clip_limit": 20, "visibility": "private", "is_active": true, "schedule": "weekly", "retention_days": 30"#
        let made = #", "last_run_at": "2026-11-16T12:00:00Z", "last_generated_playlist_id": "\#(playlist)""#
        let app = try launch(basics() + [
            Stub("GET playlist-scripts", 200, #"{"data": null}"#),
            Stub("GET playlist-scripts", 200, #"{"data": [{\#(rules)}]}"#),
            Stub("GET playlist-scripts", 200, #"{"data": [{\#(rules)}]}"#),
            Stub("GET playlist-scripts", 200, #"{"data": [{\#(rules)\#(made)}]}"#),
            Stub("POST playlist-scripts", 201, #"{"data": {\#(rules)}}"#),
            Stub("POST playlist-scripts/\(clip)/generate", 409, #"{"error": "none", "code": "NO_MATCHING_CLIPS"}"#),
            Stub("POST playlist-scripts/\(clip)/generate", 201, #"{"data": {"id": "\#(playlist)", "title": "Weekly best"}}"#),
            Stub("GET playlists/\(playlist)", 200, fixture("playlist-populated")),
            Stub("DELETE playlist-scripts/\(clip)", 200, "{}"),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["Library"])
        tap(app.item("Smart playlists"))
        XCTAssertTrue(app.staticTexts["No smart playlists yet"].waitForExistence(timeout: 10))
        capture("no smart playlists")
        try audit(app)
        app.buttons["New smart playlist"].tap()
        let name = app.textFields["Name"]
        tap(name)
        name.typeText("Weekly best")
        capture("new smart playlist")
        try audit(app)
        app.buttons["Create"].tap()

        tap(app.buttons["Make a playlist now"])
        tap(app.alerts.buttons["Make playlist"])
        XCTAssertTrue(app.staticTexts["No clips fit these rules right now."].waitForExistence(timeout: 10))
        tap(app.buttons["Make a playlist now"])
        tap(app.alerts.buttons["Make playlist"])
        XCTAssertTrue(app.buttons["Play all"].waitForExistence(timeout: 10))
        back(app)
        XCTAssertTrue(app.buttons["Open the latest playlist"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["No clips fit these rules right now."].waitForNonExistence(timeout: 10))
        capture("smart playlist")
        try audit(app)
        app.buttons["More"].tap()
        tap(app.buttons["Delete smart playlist"])
        tap(app.buttons.matching(NSPredicate(format: "label == 'Delete smart playlist'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Smart playlist deleted."].waitForExistence(timeout: 10))
    }

    func testWritesToUs() throws {
        let app = try launch(basics() + [Stub("POST contact", 400, "{}"), Stub("POST contact", 201, "{}")], account: Accounts.viewer)
        tap(app.tabBars.buttons["You"])
        tap(app.item("Help and privacy"))
        tap(app.buttons["Write to us"])
        let subject = app.textFields["Subject"]
        tap(subject)
        XCTAssertEqual(app.textFields["Your email address"].value as? String, "viewer@example.com")
        XCTAssertFalse(app.buttons["Send"].isEnabled)
        subject.typeText("A test")
        // A field with room for more lines is a text view.
        let message = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Message'")).firstMatch
        tap(message)
        message.typeText("The app is good, thank you.")
        capture("contact form")
        try audit(app)
        app.buttons["Send"].tap()
        XCTAssertTrue(app.staticTexts["Check your email address."].waitForExistence(timeout: 10))
        capture("contact form, refused")
        app.buttons["OK"].tap()
        tap(app.buttons["Send"])
        XCTAssertTrue(app.staticTexts["Message sent. We'll answer by email."].waitForExistence(timeout: 10))
    }

    func testAsksToSignInFirst() throws {
        let app = try launch(basics())
        tap(app.tabBars.buttons["Library"])
        XCTAssertTrue(app.staticTexts["Your clips, kept"].waitForExistence(timeout: 10))
        capture("library signed out")
        try audit(app)
        app.tabBars.buttons["Clips"].tap()
        tap(app.item("Number 1, Native contract fixture"))
        tap(app.buttons["Vote up"])
        XCTAssertTrue(app.staticTexts["Sign in to vote."].waitForExistence(timeout: 10))
    }

    private func basics() throws -> [Stub] {
        [
            Stub(try feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET clips/\(clip)", 200, try fixture("clip-detail")),
            Stub("GET clips/\(clip)/topics", 200, try fixture("clip-topics-empty")),
        ]
    }

    private func clipJSON() throws -> String {
        let detail = try JSONSerialization.jsonObject(with: Data(fixture("clip-detail").utf8)) as! [String: Any]
        return String(decoding: try JSONSerialization.data(withJSONObject: detail["data"]!), as: UTF8.self)
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }
}

extension LiveUITests {
    /// Keeps a clip in every way there is, finds it in the library, then puts everything back.
    func testKeepsAClip() throws {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        app.tabBars.buttons["Clips"].tap()
        tap(app.item("Number 2, "))
        let up = app.buttons["Vote up"]
        XCTAssertTrue(up.waitForExistence(timeout: 20))
        if up.isSelected { up.tap() }
        if app.buttons["Remove from saved clips"].exists { app.buttons["Remove from saved clips"].tap() }
        tap(up)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Vote up' AND selected == true")).firstMatch.waitForExistence(timeout: 10))
        tap(app.buttons["Save clip"])
        XCTAssertTrue(app.staticTexts["Saved to your library."].waitForExistence(timeout: 10))
        tap(app.buttons["Watch later"])
        tap(app.buttons["Add to queue"])
        XCTAssertTrue(app.staticTexts["Added to your queue."].waitForExistence(timeout: 10))
        tap(app.buttons["Watch later"])
        tap(app.buttons["Add to playlist"])
        tap(app.buttons["New"])
        let title = app.textFields["Title"]
        tap(title)
        title.typeText("Made by a test")
        app.buttons["Create"].tap()
        XCTAssertTrue(app.staticTexts["Added to Made by a test."].waitForExistence(timeout: 10))

        app.navigationBars.buttons.firstMatch.tap()
        tap(app.tabBars.buttons["Library"])
        tap(app.item("Saved clips"))
        XCTAssertTrue(app.buttons["Sort"].waitForExistence(timeout: 10))
        capture("live saved clips")
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.item("Playlists"))
        tap(app.item("Made by a test"))
        XCTAssertTrue(app.buttons["Play all"].waitForExistence(timeout: 20))
        capture("live playlist")
        tap(app.buttons["More"])
        tap(app.buttons["Delete playlist"])
        tap(app.buttons.matching(NSPredicate(format: "label == 'Delete playlist'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Playlist deleted."].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.item("Queue"))
        tap(app.buttons["Play all"])
        XCTAssertTrue(app.item("1 of ").waitForExistence(timeout: 20))
        capture("live playing the queue")
        app.navigationBars.buttons.firstMatch.tap()
        tap(app.buttons["More"])
        tap(app.buttons["Empty queue"])
        tap(app.buttons.matching(NSPredicate(format: "label == 'Empty queue'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Your queue is empty"].waitForExistence(timeout: 10))

        app.tabBars.buttons["Clips"].tap()
        tap(app.item("Number 2, "))
        tap(app.buttons["Remove from saved clips"])
        XCTAssertTrue(app.buttons["Save clip"].waitForExistence(timeout: 10))
        XCTAssertTrue(up.isSelected, "The vote should come back with the clip")
        up.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Vote up' AND selected == false")).firstMatch.waitForExistence(timeout: 10))
    }
    /// Makes a smart playlist and a playlist from it, then deletes both.
    func testMakesASmartPlaylist() throws {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        app.tabBars.buttons["Library"].tap()
        tap(app.item("Smart playlists"))
        tap(app.buttons["New smart playlist"])
        let name = app.textFields["Name"]
        tap(name)
        name.typeText("Rules of a test")
        tap(app.item("From"))
        tap(app.buttons["The last year"])
        app.buttons["Create"].tap()
        tap(app.buttons["Make a playlist now"])
        tap(app.alerts.buttons["Make playlist"])
        XCTAssertTrue(app.buttons["Play all"].waitForExistence(timeout: 20))
        capture("live playlist from rules")
        tap(app.buttons["More"])
        tap(app.buttons["Delete playlist"])
        tap(app.buttons.matching(NSPredicate(format: "label == 'Delete playlist'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Playlist deleted."].waitForExistence(timeout: 10))
        tap(app.buttons["More"])
        tap(app.buttons["Delete smart playlist"])
        tap(app.buttons.matching(NSPredicate(format: "label == 'Delete smart playlist'")).firstMatch)
        XCTAssertTrue(app.staticTexts["Smart playlist deleted."].waitForExistence(timeout: 10))
    }
}
