import XCTest

/// Feeds, creator and category pages, tags and collections.
@MainActor
final class DiscoveryUITests: XCTestCase {
    static let creator = """
    {"broadcaster_id": "fixture-channel", "broadcaster_name": "Fixture channel", "display_name": "Fixture channel", \
    "bio": "Plays fixtures.", "twitch_url": "https://twitch.tv/fixture", "total_clips": 1, "follower_count": 4, \
    "total_views": 42, "is_following": false}
    """
    static let offline = #"{"broadcaster_id": "fixture-channel", "is_live": false, "viewer_count": 0}"#
    static let category = """
    {"game": {"id": "00000000-0000-4000-8000-000000000002", "twitch_game_id": "fixture-category", \
    "clip_count": 1, "follower_count": 2, "is_following": false}}
    """
    private let clip = "GET clips/00000000-0000-4000-8000-000000000001"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    /// Waits for `element`, and says which one never came.
    private func appears(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "Line \(line): missing \(element)", file: file, line: line)
    }

    func testSortsAndFiltersTheFeedAndKeepsTheChoice() throws {
        let stubs = [
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET games/trending", 200, try fixture("categories-populated")),
            Stub("GET tags", 200, """
            {"tags": [{"id": "00000000-0000-4000-8000-000000000005", "name": "Content: Funny", \
            "slug": "content/funny", "lane": "detected", "display_name": "Funny"}]}
            """),
        ]
        let app = try launch(stubs)
        tap(app.buttons["Sort: Trending · Past day"])
        tap(app.buttons["Top rated"])
        appears(app.buttons["Sort: Top rated · Past day"])

        tap(app.buttons["Filters"])
        tap(app.item("Length"))
        tap(app.buttons["Short, up to 30s"])
        appears(app.switches["Hide mature clips"])
        capture("filters")
        try audit(app)
        app.buttons["Done"].tap()
        appears(app.buttons["Filters (1)"])
        appears(app.item("Number 1, Native contract fixture"))
        capture("filtered feed")
        try audit(app)

        app.terminate()
        app.launchEnvironment["CLPR_STUB_KEEP_SETTINGS"] = "1"
        app.launch()
        appears(app.buttons["Sort: Top rated · Past day"])
        tap(app.buttons["Remove filter: Short, up to 30s"])
        appears(app.buttons["Filters"])
    }

    func testAsksToSignInForTheFollowingFeed() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("POST auth/twitch/callback", 200, try fixture("auth-session")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET feeds/following", 200, #"{"success": true, "data": [], "pagination": {"total_pages": 0}}"#),
            Stub("GET broadcasters/discover", 200, try fixture("creators-populated")),
        ])
        tap(app.buttons["Following"])
        appears(app.staticTexts["Clips from creators you follow"])
        capture("following signed out")
        try audit(app)
        app.buttons["Sign in"].tap()
        tap(app.buttons["Continue with Twitch"])
        appears(app.staticTexts["Nothing from your follows yet"])
        capture("following empty")
        try audit(app)
        app.buttons["Find creators"].tap()
        appears(app.buttons["Fixture channel, 1 clip"])
    }

    func testFollowsACreatorWhoIsLive() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub(clip, 200, try fixture("clip-detail")),
            Stub("GET broadcasters/fixture-channel", 200, Self.creator),
            Stub("GET broadcasters/fixture-channel/live-status", 200, """
            {"broadcaster_id": "fixture-channel", "is_live": true, "viewer_count": 1200, \
            "stream_title": "Testing all night", "game_name": "Fixture category"}
            """),
            Stub("GET broadcasters/fixture-channel/clips", 200, """
            {"success": true, "data": [], "meta": {"page": 1, "limit": 20, "total_pages": 0}}
            """),
            Stub("POST broadcasters/fixture-channel/follow", 200, "{}"),
            Stub("DELETE broadcasters/fixture-channel/follow", 500, #"{"error": "no"}"#),
        ], account: Accounts.viewer)
        tap(app.item("Number 1, Native contract fixture"))
        tap(app.buttons["Creator, Fixture channel"])
        appears(app.staticTexts["4 followers · 1 clip · 42 views"])
        appears(app.item("Live now · 1,200 viewers"))
        app.buttons["Follow"].tap()
        appears(app.staticTexts["5 followers · 1 clip · 42 views"])
        capture("creator")
        try audit(app)
        // A failure puts it back and says so.
        app.buttons["Unfollow"].tap()
        appears(app.item("Couldn't unfollow Fixture channel."))
        XCTAssertTrue(app.buttons["Unfollow"].exists)
    }

    func testOpensACategoryAndACollection() throws {
        let list = """
        {"id": "00000000-0000-4000-8000-000000000003", "name": "Fixture collection", "description": "Put together.", \
        "clip_count": 1, "follower_count": 0, "is_following": false, "is_bookmarked": false}
        """
        let clips = try fixture("clips-populated")
            .replacingOccurrences(of: "\"data\"", with: "\"clips\"")
            .replacingOccurrences(of: "\"meta\"", with: "\"has_more\": false, \"unused\"")
        let route = "discovery-lists/00000000-0000-4000-8000-000000000003"
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET games/trending", 200, try fixture("categories-populated")),
            Stub("GET games/fixture-category", 200, Self.category),
            Stub("GET clips", 200, try fixture("clips-populated")),
            Stub("POST games/fixture-category/follow", 200, "{}"),
            Stub("GET discovery-lists", 200, "[\(list)]"),
            Stub("GET \(route)", 200, list),
            Stub("GET \(route)/clips", 200, clips),
            Stub("POST \(route)/follow", 200, "{}"),
            Stub("POST \(route)/bookmark", 200, "{}"),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["Browse"])
        tap(app.item("Categories, "))
        tap(app.buttons["Fixture category, 1 recent clip"])
        appears(app.staticTexts["2 followers · 1 clip"])
        app.buttons["Follow"].tap()
        appears(app.staticTexts["3 followers · 1 clip"])
        capture("category")
        try audit(app)

        app.tabBars.buttons["Browse"].tap()
        tap(app.item("Collections, "))
        let row = app.buttons["Fixture collection, 1 clip · Put together."]
        appears(row)
        capture("collections")
        try audit(app)
        row.tap()
        tap(app.buttons["Follow"])
        appears(app.staticTexts["1 clip · 1 follower"])
        app.buttons["Bookmark"].tap()
        appears(app.buttons["Remove bookmark"])
        capture("collection")
        try audit(app)
    }

    func testFollowsAClipsTagsAndRelatedClips() throws {
        let related = try fixture("clips-populated")
            .replacingOccurrences(of: "00000000-0000-4000-8000-000000000001", with: "00000000-0000-4000-8000-000000000004")
            .replacingOccurrences(of: "Native contract fixture", with: "A related clip")
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub(clip, 200, try fixture("clip-detail")),
            Stub("\(clip)/tags", 200, """
            {"tags": [{"id": "00000000-0000-4000-8000-000000000005", "name": "Content: Funny", \
            "slug": "content/funny", "lane": "detected", "display_name": "Funny"}]}
            """),
            Stub("\(clip)/related", 200, related),
        ])
        tap(app.item("Number 1, Native contract fixture"))
        let tag = app.buttons["Tag, Funny"]
        appears(tag)
        for _ in 0..<4 where !app.item("A related clip").isHittable { app.swipeUp() }
        XCTAssertTrue(app.item("A related clip").exists)
        capture("clip tags and related")
        try audit(app)
        for _ in 0..<4 where !tag.isHittable { app.swipeDown() }
        tag.tap()
        appears(app.navigationBars["Funny"])
        appears(app.item("Number 1, Native contract fixture"))
        capture("tag")
        try audit(app)
    }
}
