import XCTest

/// Uses the app against the disposable backend from scripts/mobile-backend.sh, which
/// shows whether requests and answers really fit. Skipped unless CLPR_LIVE is "local".
@MainActor
final class LiveUITests: XCTestCase {
    override func setUp() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["CLPR_LIVE"] != "local", "Needs the disposable backend")
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() async throws {
        if testRun?.failureCount != 0 { capture("failure") }
    }

    func testSignsInWithATestAccount() throws {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        capture("live account")
    }

    func testCommentsOnAClip() throws {
        let app = signIn()
        app.tabBars.buttons["Hot"].tap()
        tap(app.item("Number 1, "))
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Comments")).firstMatch)
        let field = app.textFields["Add a comment"].exists ? app.textFields["Add a comment"] : app.textViews["Add a comment"]
        tap(field)
        let text = "Live check \(Int.random(in: 1000...9999))"
        app.typeText(text)
        app.buttons["Post comment"].tap()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 20))
        capture("live comment")
        tap(app.buttons["Sort, Best"])
        tap(app.buttons["New"])
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 20))
        capture("live newest comments")
        tap(app.buttons["More for Mobile Viewer: \(text)"])
        tap(app.buttons["Delete"])
        tap(app.alerts.buttons["Delete"])
        XCTAssertTrue(app.staticTexts["Deleted by its author"].firstMatch.waitForExistence(timeout: 20))
    }

    /// Opens the app as a seeded account, signing in first if needed.
    func signIn() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        tap(app.tabBars.buttons["You"])
        let start = app.buttons["Sign in with Twitch"]
        if start.waitForExistence(timeout: 5) {
            start.tap()
            tap(app.buttons["Use a test account"])
        }
        return app
    }
}
