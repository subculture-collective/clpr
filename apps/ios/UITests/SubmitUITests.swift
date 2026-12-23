import XCTest

@MainActor
final class SubmitUITests: XCTestCase {
    private let preview = """
    {"success": true, "data": {"clip_id": "Fixture", "title": "A great play", "streamer_name": "Fixture Channel", \
    "game_name": "Just Chatting", "view_count": 12, "duration": 30, "thumbnail_url": ""}}
    """
    private let submission = """
    {"id": "00000000-0000-4000-8000-000000000021", "title": "A great play", "status": "pending", \
    "created_at": "2026-12-22T10:00:00Z"}
    """

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testSubmitsAClipAndListsIt() throws {
        let app = try launch([
            Stub(feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET submissions/check/Fixture", 200, #"{"success": true, "exists": false, "can_be_claimed": false}"#),
            Stub("GET submissions/metadata", 200, preview),
            Stub("POST submissions", 201, #"{"success": true, "submission": \#(submission)}"#),
            Stub("GET submissions", 200, """
            {"success": true, "meta": {"page": 1, "limit": 20, "total": 1, "total_pages": 1}, "data": [\
            {"id": "00000000-0000-4000-8000-000000000022", "custom_title": "An old play", "status": "rejected", \
            "rejection_reason": "Too short", "broadcaster_name": "Fixture Channel", "tags": ["funny"], \
            "created_at": "2026-12-01T10:00:00Z", "reviewed_at": "2026-12-02T10:00:00Z"}]}
            """),
            Stub("GET submissions/stats", 200, """
            {"success": true, "data": {"total_submissions": 4, "approved_count": 1, "rejected_count": 1, \
            "pending_count": 2, "approval_rate": 25}}
            """),
        ], account: Accounts.viewer)
        tap(app.navigationBars.buttons["Submit a clip"])
        let link = app.textFields["Clip link"]
        tap(link)
        link.typeText("https://clips.twitch.tv/Fixture\n")
        XCTAssertTrue(app.item("A great play, Fixture Channel").waitForExistence(timeout: 20))
        capture("submit preview")
        try audit(app)

        reveal(app.buttons["Submit clip"], in: app)
        capture("submit details")
        try audit(app)
        app.buttons["Submit clip"].tap()
        XCTAssertTrue(app.staticTexts["Clip submitted"].waitForExistence(timeout: 20))
        capture("submitted")
        try audit(app)

        app.buttons["My submissions"].tap()
        XCTAssertTrue(app.item("An old play, Not approved, Reason: Too short").waitForExistence(timeout: 20))
        XCTAssertTrue(app.item("Approval rate").exists)
        capture("my submissions")
        try audit(app)
    }

    /// A second clip shared from another app asks before it replaces what was typed about the first.
    func testAsksBeforeASharedClipReplacesTheDraft() throws {
        let app = try launch(
            [Stub(feed()), Stub("GET auth/me", 200, Accounts.viewer)], account: Accounts.viewer
        )
        XCTAssertTrue(app.tabBars.buttons["Clips"].waitForExistence(timeout: 20))
        let link = app.textFields["Clip link"]
        func share(_ address: String) {
            // The app's own `open` would start it again, without its settings.
            XCUIDevice.shared.system.open(URL(string: "tv.clpr.app://share?text=\(address)")!)
        }
        func waitForLink(_ address: String) {
            let shown = expectation(for: NSPredicate(format: "value == %@", address), evaluatedWith: link)
            wait(for: [shown], timeout: 20)
        }
        share("https://youtu.be/first")
        waitForLink("https://youtu.be/first")
        let title = app.textFields["Title"]
        tap(title)
        title.typeText("My own title\n")

        let question = app.alerts["Start over with the shared clip?"]
        share("https://youtu.be/second")
        let asks = question.waitForExistence(timeout: 20)
        capture("start over")
        XCTAssertTrue(asks)
        question.buttons["Cancel"].tap()
        waitForLink("https://youtu.be/first")
        XCTAssertEqual(title.value as? String, "My own title")

        share("https://youtu.be/second")
        XCTAssertTrue(question.waitForExistence(timeout: 20))
        question.buttons["Start over"].tap()
        waitForLink("https://youtu.be/second")
        XCTAssertNotEqual(title.value as? String, "My own title")
    }

    func testKeepsTheDraftAndSaysWhyItWasRefused() throws {
        let stubs = try [
            Stub(feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("POST submissions", 400, #"{"success": false, "error": "Your account has been banned and cannot submit clips."}"#),
        ]
        let app = try launch(stubs, account: Accounts.viewer)
        tap(app.tabBars.buttons["You"])
        tap(app.item("Submit a clip"))
        let link = app.textFields["Clip link"]
        tap(link)
        link.typeText("https://youtu.be/fixture")
        // The letters can arrive after typeText has returned.
        let typed = expectation(for: NSPredicate(format: "value == %@", "https://youtu.be/fixture"), evaluatedWith: link)
        wait(for: [typed], timeout: 20)

        app.terminate()
        app.launchEnvironment["CLPR_STUB_KEEP_SETTINGS"] = "1"
        app.launch()
        tap(app.tabBars.buttons["You"])
        tap(app.item("Submit a clip"))
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        XCTAssertEqual(link.value as? String, "https://youtu.be/fixture")
        reveal(app.buttons["Submit clip"], in: app)
        app.buttons["Submit clip"].tap()
        XCTAssertTrue(app.staticTexts["Your account has been banned and cannot submit clips."].waitForExistence(timeout: 20))
        capture("refused")
        try audit(app)

        app.buttons["Video file"].tap()
        XCTAssertTrue(app.buttons["Choose a video"].waitForExistence(timeout: 10))
        capture("upload")
        try audit(app)
    }

    /// Scrolls until `element` can be tapped.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 where !(element.exists && element.isHittable) { app.swipeUp() }
    }
}
