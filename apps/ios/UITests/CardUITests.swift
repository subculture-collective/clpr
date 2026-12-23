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

    private static let clip = "clips/00000000-0000-4000-8000-000000000001"

    /// A feed whose clip is featured, finished and saved by three people.
    private func marked() throws -> String {
        try feed()
            .replacingOccurrences(of: #""favorite_count": 0,"#, with: #""favorite_count": 3,"#)
            .replacingOccurrences(
                of: #""is_featured": false"#,
                with: #""is_featured": true, "watch_progress": {"progress_percent": 100, "completed": true}"#)
    }

    private static let tags = Stub("GET \(clip)/tags", 200, """
    {"tags": [
        {"id": "00000000-0000-4000-8000-000000000011", "name": "Fixture category", "slug": "game", "usage_count": 9},
        {"id": "00000000-0000-4000-8000-000000000012", "name": "Clutch", "slug": "clutch", "usage_count": 2},
        {"id": "00000000-0000-4000-8000-000000000013", "name": "Funny", "slug": "funny", "usage_count": 5},
        {"id": "00000000-0000-4000-8000-000000000014", "name": "Rare", "slug": "rare", "usage_count": 1}
    ]}
    """)

    func testShowsWhatAClipIsAndActsOnItFromItsRow() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try marked()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Self.tags,
            Stub("POST \(Self.clip)/vote", 200, #"{"success": true, "data": {"vote_score": 4, "user_vote": 1}}"#),
            Stub("POST \(Self.clip)/favorite", 200, "{}"),
        ], account: Accounts.viewer)
        let row = app.item("Number 1, Native contract fixture, ")
        appears(row)
        appears(app.item("Number 1, Native contract fixture, Fixture channel, Fixture category, Featured, Watched, "))
        XCTAssertTrue(row.label.hasSuffix("Tags: Funny, Clutch"), row.label)

        let up = app.buttons["Vote up, Native contract fixture"]
        tap(up)
        appears(app.buttons.matching(NSPredicate(format: "value == '4 points' AND selected == true")).firstMatch)
        let save = app.buttons["Save clip, Native contract fixture"]
        XCTAssertEqual(save.value as? String, "3 saves")
        save.tap()
        let saved = app.buttons["Remove from saved clips, Native contract fixture"]
        appears(saved)
        XCTAssertEqual(saved.value as? String, "4 saves")
        XCTAssertTrue(app.staticTexts["Saved to your library."].waitForNonExistence(timeout: 10))
        capture("clip row")
        try audit(app)
    }

    func testAsksToSignInFromARow() throws {
        let app = try launch([Stub("GET feeds/clips", 200, try feed()), Self.tags])
        tap(app.buttons["Vote up, Native contract fixture"])
        appears(app.staticTexts["Sign in to vote."])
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

    private static let places = Stub("GET countdowns/featured", 200, """
    {"data": [\(["overall", "games", "irl", "music"].map { slug in
        """
        {"edition_date": "2026-11-16", "series_slug": "\(slug)", "series_name": "\(slug.capitalized)", "position": 2, \
        "clip_id": "00000000-0000-4000-8000-000000000001"}
        """
    }.joined(separator: ","))]}
    """)

    func testShowsWhereAClipPlacedAndWhereItCameFrom() throws {
        let declared = """
        "creator_name": "Fixture creator", "source_metadata": {"archive_provenance": {\
        "archive": {"name": "Fixture archive"}, \
        "passage": {"url": "https://archive.test/passage", "start_ms": 62500, "end_ms": 92000}}}
        """
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET \(Self.clip)", 200, try fixture("clip-detail")
                .replacingOccurrences(of: #""creator_name": "Fixture creator""#, with: declared)
                .replacingOccurrences(of: #""favorite_count": 0"#, with: #""favorite_count": 3"#)),
            Self.places,
            Stub("GET countdowns/2026-11-16/overall", 200, try fixture("countdown-detail")),
        ])
        tap(app.item("Number 1, Native contract fixture, "))
        let place = app.buttons["#2 · Overall · Nov 16, 2026"]
        appears(place)
        appears(app.staticTexts["and 1 more"])
        appears(app.item("Source: Fixture archive passage, 1:02.5–1:32.0"))
        XCTAssertEqual(app.buttons["Save clip"].value as? String, "3 saves")
        capture("clip places and source")
        try audit(app)
        place.tap()
        appears(app.buttons["Play countdown"])
    }

    func testShowsWhereACreatorStands() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET \(Self.clip)", 200, try fixture("clip-detail")),
            Stub("GET broadcasters/fixture-channel", 200, DiscoveryUITests.creator
                .replacingOccurrences(of: #""is_following": false"#, with: #""is_following": false, "avg_vote_score": 3.5"#)),
            Stub("GET broadcasters/fixture-channel/clips", 200, try fixture("clips-populated")),
            Stub("GET broadcasters/rankings", 200, """
            {"data": [{"broadcaster_id": "another", "engagement_score": 20}, \
            {"broadcaster_id": "fixture-channel", "engagement_score": 9.5}], \
            "meta": {"total": 2, "limit": 100, "offset": 0}}
            """),
            Self.places,
        ])
        tap(app.item("Number 1, Native contract fixture, "))
        tap(app.buttons["Creator, Fixture channel"])
        appears(app.staticTexts["Average score 3.5 · Engagement score 9.5 · Rank #2"])
        appears(app.buttons["#2 · Overall · Nov 16, 2026"])
        capture("creator standing")
        try audit(app)
    }

    func testPointsOutYourOwnPlaceInTheRankings() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET leaderboards/karma", 200, """
            {"entries": [{"rank": 1, "user_id": "00000000-0000-4000-8000-000000000009", "username": "viewer", \
            "display_name": "Fixture viewer", "score": 12, "user_rank": "Member", "total_comments": 3, \
            "total_clips_submitted": 1}]}
            """),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["Browse"])
        tap(app.item("Leaderboards, "))
        appears(app.buttons["Number 1, Fixture viewer, You · Member · 12 uppies, 3 comments · 1 clip"])
        capture("your place")
        try audit(app)
    }

    func testSaysTrendingHasNoAllTime() throws {
        let app = try launch([Stub("GET feeds/clips", 200, try feed())])
        tap(app.buttons["Sort: Trending · Past day"])
        tap(app.buttons["Since tracking began"])
        appears(app.buttons["Sort: Trending · Since tracking began"])
    }
}
