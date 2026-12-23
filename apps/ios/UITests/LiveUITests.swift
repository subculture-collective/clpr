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

    /// Opens the app as a seeded account, signing in first if needed.
    private func signIn() -> XCUIApplication {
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
