import XCTest

@MainActor
final class CreatorUITests: XCTestCase {
    private let clip = "00000000-0000-4000-8000-000000000001"
    private let row = "Native contract fixture, "
    private let account = Accounts.viewer.replacingOccurrences(of: #""role""#, with: #""twitch_id": "42", "role""#)

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testManagesClips() throws {
        let off = #"{"data": {"excluded": false, "featured": false}}"#
        let placement = #"{"edition_date": "2026-11-09", "series_slug": "overall", "series_name": "All of clpr", "position": 2, "clip_id": "\#(clip)", "title": "Placed clip", "countdown": {"youtube_video_id": "abc", "view_count": 1200}}"#
        let pack = #"{"id": "\#(clip)", "week_start": "2026-11-09", "status": "ready", "bytes": 24000000, "clip_count": 3, "expires_at": "2026-11-23T12:00:00Z", "download_url": "https://clpr.test/pack.zip", "withdrawn": false}"#
        let app = try launch(basics() + [
            Stub("PUT clips/\(clip)/metadata", 200, "{}"),
            Stub("PUT clips/\(clip)/visibility", 200, "{}"),
            Stub("GET users/me/countdowns", 200, off),
            Stub("GET users/me/countdowns/placements", 200, #"{"data": [\#(placement)]}"#),
            Stub("PUT users/me/countdowns/exclusion", 200, #"{"data": {"excluded": true, "featured": false}}"#),
            Stub("GET users/me/clip-packs", 200, #"{"data": [\#(pack)]}"#),
        ], account: account)
        openDashboard(app)
        capture("dashboard")
        try audit(app)

        app.buttons["More for Native contract fixture"].tap()
        tap(app.buttons["Rename"])
        XCTAssertTrue(app.navigationBars["Rename clip"].waitForExistence(timeout: 10))
        // The end of the last line, so typing adds to the title.
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "value == 'Native contract fixture'")).firstMatch
        tap(title)
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.9)).tap()
        app.typeText(" two")
        capture("rename")
        try audit(app)
        app.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Title saved."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.item("Native contract fixture two, ").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Title saved."].waitForNonExistence(timeout: 10))

        app.buttons["More for Native contract fixture two"].tap()
        tap(app.buttons["Hide clip"])
        XCTAssertTrue(app.item("Native contract fixture two, Hidden").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Clip hidden."].waitForExistence(timeout: 10))
        capture("hidden clip")

        app.buttons["Countdowns"].tap()
        let leaveOut = app.switches["Leave my clips out"]
        XCTAssertTrue(leaveOut.waitForExistence(timeout: 10))
        XCTAssertTrue(app.item("Placed clip, #2").waitForExistence(timeout: 10))
        capture("countdowns")
        try audit(app)
        leaveOut.switches.firstMatch.tap()
        tap(app.buttons["Leave my clips out"])
        XCTAssertTrue(app.switches.matching(NSPredicate(format: "value == '1'")).firstMatch.waitForExistence(timeout: 10))

        app.buttons["Clip packs"].tap()
        XCTAssertTrue(app.item("Week of Nov 9, 2026").waitForExistence(timeout: 10))
        XCTAssertTrue(app.item("Download, Week of").exists)
        capture("clip packs")
        try audit(app)
    }

    func testReadsAnalytics() throws {
        let path = "GET creators/Fixture%20creator/analytics"
        let ranked = try clipJSON().replacingOccurrences(of: #""view_count""#, with: #""views": 40, "engagement_rate": 0.075, "view_count""#)
        let points = (1...9).map { #"{"date": "2026-11-0\#($0)T00:00:00Z", "value": \#($0 * 3)}"# }.joined(separator: ",")
        let app = try launch(basics() + [
            Stub("\(path)/overview", 200, #"{"total_clips": 4, "total_views": 1234, "total_upvotes": 12, "total_comments": 3, "avg_engagement_rate": 0.0125, "follower_count": 7}"#),
            Stub("\(path)/clips", 200, #"{"clips": [\#(ranked)]}"#),
            Stub("\(path)/trends", 200, #"{"data": [\#(points)]}"#),
            Stub("\(path)/audience", 200, #"{"top_countries": [{"country": "DE", "view_count": 60, "percentage": 60}], "device_types": [{"device_type": "mobile", "view_count": 75, "percentage": 75}], "total_views": 100}"#),
        ], account: account)
        openDashboard(app)
        app.buttons["Analytics"].tap()
        XCTAssertTrue(app.item("Total views").waitForExistence(timeout: 10))
        capture("analytics")
        try audit(app)
        scroll(app, to: app.staticTexts["135 in total. Most on Nov 9: 27."].firstMatch)
        capture("trends")
        try audit(app)
        scroll(app, to: app.item("Germany"))
        app.swipeUp()
        capture("audience")
        try audit(app)
    }

    private func openDashboard(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["You"])
        tap(app.item("Creator tools"))
        XCTAssertTrue(app.item("Creator dashboard").waitForExistence(timeout: 10))
        capture("creator tools")
        app.item("Creator dashboard").tap()
        XCTAssertTrue(app.item(row).waitForExistence(timeout: 10))
    }

    private func scroll(_ app: XCUIApplication, to element: XCUIElement) {
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "Missing \(element)")
    }

    private func basics() throws -> [Stub] {
        [
            Stub(try fixture("clips-populated")),
            Stub("GET auth/me", 200, account),
            Stub("GET creators/42/clips", 200, #"{"data": [\#(try clipJSON())], "meta": {"has_next": false}}"#),
        ]
    }

    private func clipJSON() throws -> String {
        let page = try JSONSerialization.jsonObject(with: Data(fixture("clip-detail").utf8)) as? [String: Any]
        let clip = try XCTUnwrap(page?["data"])
        return String(decoding: try JSONSerialization.data(withJSONObject: clip), as: UTF8.self)
    }
}
