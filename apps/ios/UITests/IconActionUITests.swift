import XCTest

@MainActor final class IconActionUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testOpensWhatTheIconOffers() throws {
        let app = try launch([Stub(try feed())])
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 20))
        // Signed out, saved clips leads to the library, which says why to sign in.
        for (action, title) in [("Search", "Search"), ("Saved clips", "Library"), ("Submit a clip", "Submit a clip")] {
            XCUIDevice.shared.press(.home)
            let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let icon = home.icons["clpr"].firstMatch
            XCTAssertTrue(icon.waitForExistence(timeout: 20))
            icon.press(forDuration: 1.5)
            let button = home.buttons[action].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 20), action)
            if action == "Search" { capture("icon menu") }
            button.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 20), title)
        }
    }
}
