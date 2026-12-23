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

    func testOpensTheClipsOfWhoeverMadeOne() throws {
        let made = #""creator_name": "Fixture creator", "creator_id": "fixture-creator""#
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET clips/00000000-0000-4000-8000-000000000001", 200, try fixture("clip-detail")
                .replacingOccurrences(of: #""creator_name": "Fixture creator""#, with: made)),
            Stub("GET creators/fixture-creator/clips", 200, try fixture("clips-populated")),
        ])
        tap(app.item("Number 1, Native contract fixture, "))
        tap(app.buttons["Clipped by Fixture creator"])
        appears(app.staticTexts["Clips made by Fixture creator"])
        appears(app.item("Native contract fixture, "))
        capture("clipped by")
        try audit(app)
    }

    func testPlaysACountdown() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET countdowns", 200, try fixture("countdowns-populated")),
            Stub("GET countdowns/2026-11-16/overall", 200, try fixture("countdown-detail")),
            Stub("GET clips/00000000-0000-4000-8000-000000000001", 200, try fixture("clip-detail")),
        ])
        tap(app.tabBars.buttons["Browse"])
        tap(app.item("Daily countdowns, "))
        tap(app.item("Top 10: Overall, "))
        appears(app.buttons["Play countdown"])
        capture("countdown")
        try audit(app)
        app.buttons["Play countdown"].tap()
        appears(app.buttons["Open clip page"])
        appears(app.item("1 of 1 · "))
    }

    func testShowsHowFarEachClipInTheHistoryGot() throws {
        let clip = try XCTUnwrap(
            (JSONSerialization.jsonObject(with: Data(try fixture("clip-detail").utf8)) as? [String: Any])?["data"])
        let history: [String: Any] = ["history": [[
            "id": "00000000-0000-4000-8000-000000000003", "progress_percent": 40, "progress_seconds": 12,
            "duration_seconds": 30, "completed": false, "watched_at": "2026-11-16T12:00:00Z", "clip": clip,
        ]], "total": 1]
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET watch-history", 200, String(decoding: JSONSerialization.data(withJSONObject: history), as: UTF8.self)),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["Library"])
        tap(app.item("Watch history, "))
        let row = app.item("Native contract fixture, ")
        appears(row)
        XCTAssertTrue(row.label.contains("0:12 of 0:30 · 40 percent watched"), row.label)
        XCTAssertTrue(row.label.hasSuffix(", Resume"), row.label)
        capture("history")
        try audit(app)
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
