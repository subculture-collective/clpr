import XCTest

/// Search, and what Browse adds for finding clips.
@MainActor
final class FindingUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// Waits for `element`, and says which one never came.
    private func appears(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "Line \(line): missing \(element)", file: file, line: line)
    }

    func testSearchesEverythingAndKeepsSavedSearches() throws {
        let found = try fixture("search-populated").replacingOccurrences(of: #""creators": []"#, with: """
        "creators": [{"id": "00000000-0000-4000-8000-000000000005", "username": "fixture-fan", \
        "display_name": "Fixture fan", "karma_points": 3, "bio": "Clips speedruns."}]
        """)
        let app = try launch(
            [
                Stub("GET feeds/clips", 200, try feed()), Stub("GET auth/me", 200, Accounts.viewer),
                Stub("GET search/history", 200, #"{"search_history": [{"query": "comeback"}]}"#),
                Stub("GET search/trending", 200, #"{"trending_searches": [{"query": "speedrun"}]}"#),
                Stub("GET search/suggestions", 200, """
                {"suggestions": [{"text": "Fixture category", "type": "game"}, {"text": "Content: Funny", "type": "tag"}]}
                """),
                Stub("GET search", 200, found),
                Stub("GET games/trending", 200, try fixture("categories-populated")),
                Stub("GET tags", 200, #"{"tags": []}"#),
            ],
            account: Accounts.viewer
        )
        tap(app.tabBars.buttons["Search"])
        appears(app.buttons["speedrun"])
        appears(app.buttons["comeback"])
        capture("search start")
        try auditFinding(app)

        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("fix")
        let suggestion = app.buttons["Fixture category, Category"]
        appears(suggestion)
        capture("suggestions")
        try auditFinding(app)
        suggestion.tap()
        appears(app.buttons["Fixture fan, @fixture-fan · 3 uppies, Clips speedruns."])
        appears(app.staticTexts["1 result"])
        appears(app.staticTexts["Creators"])
        capture("search results")
        try auditFinding(app)

        tap(app.buttons["Save search"])
        let name = app.alerts["Save search"].textFields.firstMatch
        appears(name)
        capture("name search")
        tap(name)
        name.typeText("Fixture finds")
        app.alerts.buttons["Save"].tap()
        appears(app.buttons["Remove saved search"])
        tap(app.buttons["Sort: Relevance"])
        tap(app.buttons["Recent"])
        tap(app.buttons["Filters"])
        tap(app.item("Time"))
        tap(app.buttons["Past week"])
        appears(app.buttons["Done"])
        capture("search filters")
        try auditFinding(app)
        app.buttons["Done"].tap()
        appears(app.buttons["Filters (1)"])
        appears(app.buttons["Remove filter: Past week"])

        tap(app.buttons["Clear text"])
        let remove = app.buttons["Remove saved search Fixture finds"]
        appears(remove)
        appears(app.buttons["Fixture finds, “Fixture category”"])
        capture("saved searches")
        try auditFinding(app)
        tap(app.buttons["Clear all"])
        appears(app.staticTexts["This removes every saved search from this device."])
        capture("clear saved searches")
        app.buttons.matching(identifier: "Clear all").allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 10))
    }

    func testBrowsesTagsRankingsAndLiveCreators() throws {
        let funny = """
        {"id": "00000000-0000-4000-8000-000000000005", "name": "Content: Funny", "slug": "content/funny", \
        "lane": "detected", "display_name": "Funny", "usage_count": 3}
        """
        let group = """
        {"id": "00000000-0000-4000-8000-000000000006", "name": "Taxonomy: Content", "slug": "content", \
        "lane": "root", "display_name": "Content", "child_count": 1
        """
        func playlist(_ id: Int, _ title: String) -> String {
            #"{"id": "00000000-0000-4000-8000-00000000000\#(id)", "title": "\#(title)", "clip_count": 2, "visibility": "public"}"#
        }
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()), Stub("GET tags", 200, "{\"tags\": [\(funny)]}"),
            Stub("GET tags/tree", 200, "{\"tags\": [\(group)}]}"),
            Stub("GET tags/tree", 200, "{\"tags\": [\(group), \"children\": [\(funny)]}]}"),
            Stub("GET tags/search", 200, "{\"tags\": [\(funny)]}"),
            Stub("GET leaderboards/karma", 200, """
            {"entries": [{"rank": 1, "username": "fixture-fan", "display_name": "Fixture fan", "score": 12}, \
            {"rank": 2, "username": "newcomer", "display_name": "Newcomer", "score": 0}]}
            """),
            Stub("GET leaderboards/engagement", 200, #"{"entries": []}"#),
            Stub("GET broadcasters/rankings", 200, """
            {"data": [{"broadcaster_id": "fixture-channel", "broadcaster_name": "Fixture channel", "total_clips": 4, \
            "total_comments": 1, "follower_count": 2, "engagement_score": 9.5}], "meta": {"total": 1, "limit": 100, "offset": 0}}
            """),
            Stub("GET broadcasters/discover", 200, try fixture("creators-populated")),
            Stub("GET broadcasters/live", 200, """
            {"data": [{"broadcaster_id": "fixture-live", "user_name": "Fixture streamer", \
            "stream_title": "Testing all night", "viewer_count": 1200}]}
            """),
            Stub("GET playlists/today", 200, "{\"data\": \(playlist(1, "Fixtures of the day"))}"),
            Stub("GET playlists/featured", 200, "{\"data\": [\(playlist(2, "Picked fixtures"))]}"),
            Stub("GET playlists/public", 200, #"{"data": [], "meta": {"has_next": false}}"#),
        ])
        tap(app.tabBars.buttons["Browse"])
        appears(app.staticTexts["Watch"])
        capture("browse")
        try auditFinding(app)

        open("Tags", in: app)
        appears(app.staticTexts["Trending this week"])
        capture("tags")
        try auditFinding(app)
        tap(app.item("Content, "))
        appears(app.buttons["Funny, 3 clips"])
        capture("tag group")
        try auditFinding(app)
        back(app)
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("fun")
        appears(app.buttons["Tag, Funny, 3 clips"])
        XCTAssertTrue(app.staticTexts["Trending this week"].waitForNonExistence(timeout: 10))
        capture("tag search")
        try auditFinding(app)
        tap(app.buttons["Clear text"])
        // Leaving the search field and then the screen takes a tap each.
        for _ in 0..<3 where !app.item("Leaderboards, ").waitForExistence(timeout: 2) { back(app) }

        open("Leaderboards", in: app)
        appears(app.buttons["Number 1, Fixture fan, 12 uppies"])
        XCTAssertFalse(app.item("Number 2, ").exists)
        capture("leaderboard")
        try auditFinding(app)
        app.buttons["Engagement"].tap()
        appears(app.staticTexts["No rankings yet"])
        app.buttons["Creators"].tap()
        appears(app.buttons["Number 1, Fixture channel, Engagement score 9.5 · 4 clips · 1 comment · 2 followers"])
        capture("creator rankings")
        try auditFinding(app)
        back(app)

        open("Creators", in: app)
        appears(app.buttons["Fixture streamer, 1.2K viewers · Testing all night"])
        appears(app.staticTexts["Live right now"])
        capture("live creators")
        try auditFinding(app)
        back(app)

        open("Playlists", in: app)
        appears(app.buttons["Fixtures of the day, 2 clips"])
        appears(app.buttons["Picked fixtures, 2 clips"])
        capture("featured playlists")
        try auditFinding(app)
    }

    /// Opens one of Browse's entries.
    private func open(_ section: String, in app: XCUIApplication) {
        let row = app.item(section + ", ")
        appears(row)
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
    }

    private func back(_ app: XCUIApplication) {
        tap(app.navigationBars.buttons.firstMatch)
    }
}

extension XCTestCase {
    /// The audit, without what it says about Apple's own parts: the search field's text doesn't
    /// grow, its clear button is small on iOS 26, the keyboard's own keys, and the contrast of
    /// whatever is under the keyboard or the glass tab bar.
    @MainActor func auditFinding(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            if issue.auditType == .textClipped, element?.elementType == .searchField { return true }
            if issue.auditType == .hitRegion, element?.label == "Clear text" { return true }
            if let element {
                let keyboard = [app.otherElements["Typing Predictions"], app.keyboards.firstMatch]
                    .filter(\.exists).map(\.frame.minY).min()
                if let keyboard, element.frame.minY >= keyboard - 1 { return true }
                // As in `audit`: larger text pushes the lower half of a list out of the audit's sight.
                if issue.auditType == .dynamicType, element.frame.midY > (keyboard ?? app.frame.height) * 0.5 { return true }
                let covers = [keyboard, app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : nil]
                if issue.auditType == .contrast, covers.compactMap(\.self).contains(where: { element.frame.maxY > $0 }) {
                    return true
                }
            }
            if let element, element.elementType == .button, issue.auditType == .contrast || issue.auditType == .dynamicType,
               app.navigationBars.allElementsBoundByIndex.contains(where: { $0.frame.contains(element.frame) }) {
                return true
            }
            XCTFail("\(issue.compactDescription): \(element?.label ?? "unknown element")", file: file, line: line)
            return true
        }
    }
}
