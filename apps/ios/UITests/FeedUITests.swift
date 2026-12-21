import XCTest

@MainActor
final class FeedUITests: XCTestCase {
    private let fixtureClip = "Number 1, Native contract fixture, Fixture channel, Fixture category, 42 views"

    override func setUp() async throws {
        continueAfterFailure = false
    }

    func testShowsClipsAndPassesTheAccessibilityAudit() throws {
        let app = try launch([(200, fixture("clips-populated"))])
        XCTAssertTrue(clip(fixtureClip, in: app).waitForExistence(timeout: 20))
        capture("populated")
        try app.performAccessibilityAudit()
    }

    func testShowsAnEmptyFeed() throws {
        let app = try launch([(200, fixture("clips-empty"))])
        XCTAssertTrue(app.staticTexts["No clips yet"].waitForExistence(timeout: 20))
    }

    func testRecoversFromAFailedLoad() throws {
        let app = try launch([(0, ""), (200, fixture("clips-populated"))])
        XCTAssertTrue(app.staticTexts["You're offline"].waitForExistence(timeout: 20))
        capture("offline")
        app.buttons["Try again"].tap()
        XCTAssertTrue(clip(fixtureClip, in: app).waitForExistence(timeout: 20))
    }

    func testLoadsTheNextPageAndRetriesIt() throws {
        let first = try fixture("clips-populated").replacingOccurrences(of: "\"has_next\": false", with: "\"has_next\": true")
        let second = try fixture("clips-populated")
            .replacingOccurrences(of: "00000000-0000-4000-8000-000000000001", with: "00000000-0000-4000-8000-000000000002")
            .replacingOccurrences(of: "Native contract fixture", with: "Second page")
        let app = try launch([(200, first), (0, ""), (200, second)])
        let retry = app.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        retry.tap()
        XCTAssertTrue(clip("Number 2, Second page, Fixture channel, Fixture category, 42 views", in: app).waitForExistence(timeout: 20))
    }

    /// Reads the real API. Run with TEST_RUNNER_CLPR_LIVE=1; CI does not depend on the network.
    func testShowsTheLiveFeed() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLPR_LIVE"] == "1", "Set TEST_RUNNER_CLPR_LIVE=1 to run")
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(clip(startingWith: "Number 1, ", in: app).waitForExistence(timeout: 30))
        sleep(3) // Thumbnails.
        capture("live")
        for _ in 0..<40 where !clip(startingWith: "Number 27, ", in: app).exists { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(clip(startingWith: "Number 27, ", in: app).exists, "The second page did not load")
        capture("live page 2")
    }

    private func launch(_ responses: [(Int, String)]) throws -> XCUIApplication {
        let app = XCUIApplication()
        let stubs = responses.map { ["status": $0.0, "body": $0.1] as [String: Any] }
        app.launchEnvironment["CLPR_STUB_RESPONSES"] = String(
            decoding: try JSONSerialization.data(withJSONObject: stubs), as: UTF8.self
        )
        app.launch()
        return app
    }

    private func clip(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func clip(startingWith prefix: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"))
        return try String(contentsOf: url, encoding: .utf8)
    }
}
