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

    func testSignsInWithATestAccount() throws {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        capture("live account")
    }

    /// Leaves a submission waiting for review, which a disposable backend can keep.
    func testSubmitsAClip() throws {
        // A draft left by an earlier run would be typed onto.
        let app = signIn(["-submissionDraft", ""])
        tap(app.item("Submit a clip"))
        let link = app.textFields["Clip link"]
        tap(link)
        link.typeText("https://clips.twitch.tv/clpr-e2e-ios-\(Int(Date().timeIntervalSince1970))")
        XCTAssertTrue(app.item("Candidate submission clpr-e2e-ios").waitForExistence(timeout: 30))
        for _ in 0..<5 where !app.buttons["Submit clip"].isHittable { app.swipeUp() }
        capture("live submit")
        app.buttons["Submit clip"].tap()
        XCTAssertTrue(app.staticTexts["Clip submitted"].waitForExistence(timeout: 30))
        app.buttons["My submissions"].tap()
        XCTAssertTrue(app.item("Candidate submission clpr-e2e-ios").waitForExistence(timeout: 20))
        capture("live submissions")
    }

    /// Opens the app as a seeded account, signing in first if needed.
    private func signIn(_ arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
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
