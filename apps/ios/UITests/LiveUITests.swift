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
        app.tabBars.buttons["Clips"].tap()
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

    func testFollowsFromTheFeedAndBack() {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        tap(app.tabBars.buttons["Clips"])
        let ranked = app.item("Number 1, ")
        XCTAssertTrue(ranked.waitForExistence(timeout: 30))
        capture("live feed")
        app.buttons["Following"].tap()
        XCTAssertTrue(app.scrollViews.buttons.element(boundBy: 0).waitForExistence(timeout: 30))
        capture("live following")
        app.buttons["All clips"].tap()

        tap(ranked)
        let creator = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Creator, '")).firstMatch
        togglesFollow(behind: creator, in: app, "live creator")
        let category = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Category, '")).firstMatch
        togglesFollow(behind: category, in: app, "live category")
        let tag = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tag, '")).firstMatch
        for _ in 0..<4 where !tag.isHittable { app.swipeUp() }
        capture("live clip extras")
        tap(tag)
        XCTAssertTrue(app.item("Number 1, ").waitForExistence(timeout: 30))
        capture("live tag")
        // Back past the tag and the clip, to where the tab bar is.
        app.navigationBars.buttons.firstMatch.tap()
        sleep(2)
        app.navigationBars.buttons.firstMatch.tap()

        tap(app.tabBars.buttons["Browse"])
        tap(app.item("Collections, "))
        XCTAssertTrue(app.staticTexts["No collections yet"].waitForExistence(timeout: 30))
        capture("live collections")
    }

    /// Follows or unfollows on the page behind `link`, checks that the server kept it, and puts it back.
    private func togglesFollow(behind link: XCUIElement, in app: XCUIApplication, _ name: String) {
        for _ in 0..<4 where !link.isHittable { app.swipeUp() }
        tap(link)
        let follow = app.buttons["Follow"]
        let unfollow = app.buttons["Unfollow"]
        // The button starts as Follow until the page has read the state.
        sleep(3)
        let wasFollowing = unfollow.exists
        let (before, after) = wasFollowing ? (unfollow, follow) : (follow, unfollow)
        tap(before)
        XCTAssertTrue(after.waitForExistence(timeout: 10))
        sleep(2)
        app.navigationBars.buttons.firstMatch.tap()
        tap(link)
        XCTAssertTrue(after.waitForExistence(timeout: 30), "The server didn't keep the change")
        sleep(2)
        capture(name)
        after.tap()
        XCTAssertTrue(before.waitForExistence(timeout: 10))
        sleep(2)
        app.navigationBars.buttons.firstMatch.tap()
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
