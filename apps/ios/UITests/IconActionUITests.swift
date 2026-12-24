import XCTest

@MainActor final class IconActionUITests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    func testOpensWhatTheIconOffers() throws {
        let app = try launch([Stub(try feed())])
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 20))
        // Signed out, saved clips leads to the library, which says why to sign in.
        // Search comes second so that the submit sheet doesn't cover another sign-in button.
        for (action, title) in [("Saved clips", "Library"), ("Search", "Search"), ("Submit a clip", "Submit a clip")] {
            XCUIDevice.shared.press(.home)
            let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            XCTAssertTrue(home.icons["clpr"].firstMatch.waitForExistence(timeout: 20))
            // The widget has the same name and is much wider.
            let icon = try XCTUnwrap(
                home.icons.matching(identifier: "clpr").allElementsBoundByIndex.first { $0.frame.width < 120 }, "No icon")
            icon.press(forDuration: 1.5)
            let button = home.buttons[action].firstMatch
            let offered = button.waitForExistence(timeout: 20)
            if action == "Search" { capture("icon menu") }
            XCTAssertTrue(offered, "The icon doesn't offer \(action): \(home.buttons.allElementsBoundByIndex.map(\.label))")
            button.tap()
            // A slow CI host can need more than 20 seconds to come back from the home screen.
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 60), title)
        }
        // Signing in comes up over the sheet.
        tap(app.buttons["Sign in with Twitch"])
        XCTAssertTrue(app.navigationBars["Sign in"].waitForExistence(timeout: 10))
        capture("sign in over a link")
    }

    /// From a clip's own page, as another app would share its address.
    func testOpensWhatIsSharedToTheApp() throws {
        let app = try launch([Stub(try feed())])
        tap(app.item("Native contract fixture"))
        tap(app.buttons["Share clip"])
        let row = app.cells["clpr"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "clpr isn't in the share sheet")
        capture("share sheet")
        row.tap()
        // iOS asks this the first time that something else opens the app.
        let agree = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Open"]
        if agree.waitForExistence(timeout: 10) { agree.tap() }
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 20), "The shared clip did not open")
        capture("opened from the share sheet")
    }
}
