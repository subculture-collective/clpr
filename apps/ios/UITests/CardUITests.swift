import XCTest

/// What rows and pages show about a clip, and the pages reached from them.
@MainActor
final class CardUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    private func appears(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "Line \(line): missing \(element)", file: file, line: line)
    }

    func testSortsATopicAndOpensARelatedCategory() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET categories", 200, try fixture("topics-populated")),
            Stub("GET categories/fixture-topic/clips", 200, try fixture("topic-clips")),
            Stub("GET categories/fixture-topic/games", 200, """
            {"games": [{"twitch_game_id": "fixture-category", "name": "Fixture category", "clip_count": 5}]}
            """),
            Stub("GET games/fixture-category", 200, DiscoveryUITests.category),
            Stub("GET clips", 200, try fixture("clips-populated")),
        ])
        tap(app.tabBars.buttons["Browse"])
        tap(app.item("Topics, "))
        tap(app.item("Fixture topic, "))
        appears(app.buttons["Fixture category · 5 clips"])
        tap(app.buttons["Sort: Hot"])
        tap(app.buttons["Top rated"])
        appears(app.buttons["Sort: Top rated · All time"])
        appears(app.item("Native contract fixture, "))
        capture("topic")
        try audit(app)
        app.buttons["Fixture category · 5 clips"].tap()
        appears(app.navigationBars["Fixture category"])
    }
}
