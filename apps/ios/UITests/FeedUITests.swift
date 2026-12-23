import XCTest

@MainActor
final class FeedUITests: XCTestCase {
    private let fixtureClip = "Number 1, Native contract fixture, Fixture channel, Fixture category, 42 views, 3 points"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testShowsClipsAndPassesTheAccessibilityAudit() throws {
        let app = try launch([(200, feed())])
        XCTAssertTrue(clip(fixtureClip, in: app).waitForExistence(timeout: 20))
        capture("populated")
        try audit(app)
    }

    func testShowsAnEmptyFeed() throws {
        let app = try launch([(200, feed("clips-empty"))])
        XCTAssertTrue(app.staticTexts["Nothing is trending yet"].waitForExistence(timeout: 20))
    }

    func testRecoversFromAFailedLoad() throws {
        let app = try launch([(0, ""), (200, feed())])
        XCTAssertTrue(app.staticTexts["You're offline"].waitForExistence(timeout: 20))
        capture("offline")
        app.buttons["Try again"].tap()
        XCTAssertTrue(clip(fixtureClip, in: app).waitForExistence(timeout: 20))
    }

    func testLoadsTheNextPageAndRetriesIt() throws {
        let first = try feed().replacingOccurrences(of: "\"has_more\": false", with: "\"has_more\": true, \"cursor\": \"next\"")
        let second = try feed()
            .replacingOccurrences(of: "00000000-0000-4000-8000-000000000001", with: "00000000-0000-4000-8000-000000000002")
            .replacingOccurrences(of: "Native contract fixture", with: "Second page")
        let app = try launch([(200, first), (0, ""), (200, second)])
        let retry = app.buttons["Try again"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        retry.tap()
        XCTAssertTrue(clip("Number 2, Second page, Fixture channel, Fixture category, 42 views, 3 points", in: app).waitForExistence(timeout: 20))
    }

    func testOpensAClipAndItsPlayer() throws {
        let app = try launch([(200, feed()), (200, fixture("clip-detail"))])
        openFixtureClip(in: app)
        XCTAssertTrue(app.staticTexts["Clipped by Fixture creator"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.links["Watch on Twitch"].exists || app.buttons["Watch on Twitch"].exists)
        capture("detail")
        try audit(app)
        playRotatingIfNeeded(in: app)
    }

    func testBrowsesCountdownsToAClip() throws {
        let app = try launch([
            (200, feed()), (0, ""), (200, fixture("countdowns-populated")), (0, ""),
            (200, fixture("countdown-detail")), (0, ""), (200, fixture("clip-detail")), (200, fixture("clip-topics")),
            (200, fixture("topic-clips")),
        ])
        browse("Daily countdowns", in: app)
        XCTAssertTrue(app.staticTexts["You're offline"].waitForExistence(timeout: 10))
        app.buttons["Try again"].tap()
        let edition = app.buttons["Top 10: Overall, #2: Native contract fixture · Fixture channel"]
        XCTAssertTrue(edition.waitForExistence(timeout: 10))
        // The next page fails, which must not hide the first.
        XCTAssertTrue(app.buttons["Try again"].waitForExistence(timeout: 10))
        capture("countdowns")
        try audit(app)
        edition.tap()
        let entry = app.buttons["Number 2, Native contract fixture, Fixture channel"]
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        capture("countdown")
        try audit(app)
        entry.tap()
        XCTAssertTrue(app.staticTexts["You're offline"].waitForExistence(timeout: 10))
        app.buttons["Try again"].tap()
        XCTAssertTrue(app.staticTexts["Clipped by Fixture creator"].waitForExistence(timeout: 10))
        let topic = app.buttons["Topic, Fixture topic"]
        XCTAssertTrue(topic.waitForExistence(timeout: 10))
        capture("clip links")
        topic.tap()
        XCTAssertTrue(app.navigationBars["Fixture topic"].waitForExistence(timeout: 10))
        XCTAssertTrue(clip(startingWith: "Native contract fixture, Fixture channel", in: app).waitForExistence(timeout: 10))
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "Going back lost the countdown")
    }

    func testBrowsesCreatorsCategoriesAndTopics() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET broadcasters/discover", 200, try fixture("creators-populated")),
            Stub("GET broadcasters/fixture-channel/clips", 200, #"{"data": [], "meta": {"total_pages": 0}}"#),
            Stub("GET broadcasters/fixture-channel", 200, DiscoveryUITests.creator),
            Stub("GET games/trending", 200, try fixture("categories-populated")),
            Stub("GET clips", 200, try fixture("clips-populated")),
            Stub("GET categories", 200, try fixture("topics-populated")),
            Stub("GET categories/fixture-topic/clips", 404, try fixture("countdown-unavailable")),
        ])
        browse("Creators", in: app)
        let creator = app.buttons["Fixture channel, 1 clip"]
        XCTAssertTrue(creator.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Moving now"].exists)
        capture("creators")
        try audit(app)
        creator.tap()
        XCTAssertTrue(app.staticTexts["No clips yet"].waitForExistence(timeout: 10))
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }

        browse("Categories", in: app)
        app.buttons["Fixture category, 1 recent clip"].tap()
        XCTAssertTrue(clip(startingWith: "Native contract fixture, Fixture channel", in: app).waitForExistence(timeout: 10))
        for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }

        browse("Topics", in: app)
        app.buttons["Fixture topic, Clips about fixtures"].tap()
        XCTAssertTrue(app.staticTexts["Page unavailable"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Try again"].exists)
    }

    func testOpensAPlaylistAndRecoversFromAPrivateOne() throws {
        let playlist = try fixture("playlist-populated")
        let object = try JSONSerialization.jsonObject(with: Data(playlist.utf8)) as! [String: Any]
        let list = try JSONSerialization.data(withJSONObject: ["data": [object["data"]!], "meta": ["has_next": false]])
        let opened = "GET playlists/\((object["data"] as! [String: Any])["id"] as! String)"
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()),
            Stub("GET playlists/public", 200, String(decoding: list, as: UTF8.self)),
            Stub(opened, 200, playlist), Stub(opened, 404, try fixture("playlist-private-or-missing")),
        ])
        browse("Playlists", in: app)
        let row = app.buttons["Public fixture playlist, 1 clip"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        try audit(app)
        row.tap()
        XCTAssertTrue(app.buttons["Play all"].waitForExistence(timeout: 10))
        XCTAssertTrue(clip(startingWith: "Native contract fixture, Fixture channel", in: app).exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.staticTexts["Page unavailable"].waitForExistence(timeout: 10))
        try audit(app)
    }

    func testExplainsHelpAndPrivacy() throws {
        let app = try launch([(200, feed())])
        browse("Help and privacy", in: app, tab: "You")
        XCTAssertTrue(app.staticTexts["What this app sends"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Open the contact form"].exists || app.links["Open the contact form"].exists)
        XCTAssertTrue(app.buttons["Read the privacy policy"].exists || app.links["Read the privacy policy"].exists)
        capture("help")
        try audit(app)
    }

    /// Walks the main screens at the largest text size.
    func testStaysUsableWithTheLargestText() throws {
        let app = try launch(
            [
                Stub("GET feeds/clips", 200, try feed()),
                Stub("GET clips/00000000-0000-4000-8000-000000000001", 200, try fixture("clip-detail")),
                Stub("GET clips/00000000-0000-4000-8000-000000000001/topics", 200, try fixture("clip-topics")),
                Stub("GET broadcasters/discover", 200, try fixture("creators-populated")),
                Stub("GET games/trending", 200, try fixture("categories-populated")),
                Stub("GET categories", 200, try fixture("topics-populated")),
                Stub("GET playlists/public", 0, ""),
            ],
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        )
        XCTAssertTrue(clip(fixtureClip, in: app).waitForExistence(timeout: 20))
        capture("large feed")
        clip(fixtureClip, in: app).tap()
        let report = app.buttons["Report this clip"].exists ? app.buttons["Report this clip"] : app.links["Report this clip"]
        XCTAssertTrue(app.buttons["Topic, Fixture topic"].waitForExistence(timeout: 10))
        capture("large detail")
        for _ in 0..<6 where !report.isHittable { app.swipeUp() }
        XCTAssertTrue(report.isHittable)
        capture("large detail end")
        app.navigationBars.buttons.firstMatch.tap()
        for section in ["Creators", "Categories", "Topics", "Playlists", "Help and privacy"] {
            browse(section, in: app, tab: section == "Help and privacy" ? "You" : "Browse")
            XCTAssertTrue(app.navigationBars[section].waitForExistence(timeout: 10), section)
            if section == "Playlists" { XCTAssertTrue(app.staticTexts["You're offline"].waitForExistence(timeout: 10)) }
            capture("large \(section)")
            app.navigationBars.buttons.firstMatch.tap()
        }
    }

    /// Opens every kind of page from the real API.
    func testBrowsesLive() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLPR_LIVE"] == "1", "Set TEST_RUNNER_CLPR_LIVE=1 to run")
        let app = XCUIApplication()
        app.launch()
        for section in ["Playlists", "Creators", "Categories", "Topics", "Daily countdowns"] {
            browse(section, in: app)
            let row = app.scrollViews.buttons.element(boundBy: 1)
            XCTAssertTrue(row.waitForExistence(timeout: 30), section)
            sleep(2) // Thumbnails.
            capture("live \(section)")
            row.tap()
            let clip = app.scrollViews.buttons.matching(NSPredicate(format: "label CONTAINS ', '")).firstMatch
            XCTAssertTrue(app.navigationBars[section].waitForNonExistence(timeout: 10), section)
            XCTAssertTrue(clip.waitForExistence(timeout: 30), section)
            sleep(2)
            capture("live \(section) page")
            guard section == "Daily countdowns" else {
                for _ in 0..<2 { app.navigationBars.buttons.firstMatch.tap() }
                continue
            }
            clip.tap()
            XCTAssertTrue(app.buttons["Watch on Twitch"].waitForExistence(timeout: 30) || app.links["Watch on Twitch"].exists)
            sleep(2)
            capture("live clip links")
        }
    }

    private func browse(_ section: String, in app: XCUIApplication, tab name: String = "Browse") {
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", section + ", ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        for _ in 0..<8 where !row.isHittable { app.swipeUp() }
        row.tap()
    }

    func testShowsARemovedClip() throws {
        let app = try launch([(200, feed()), (404, fixture("clip-removed"))])
        openFixtureClip(in: app)
        XCTAssertTrue(app.staticTexts["Clip unavailable"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Play clip"].exists)
    }

    func testSearchesRecoversAndOpensAResult() throws {
        let app = try launch([
            Stub("GET feeds/clips", 200, try feed()), Stub("GET search", 200, try fixture("search-empty")),
            Stub("GET search", 429, try fixture("search-rate-limited")),
            Stub("GET search", 200, try fixture("search-populated")),
            Stub("GET clips/00000000-0000-4000-8000-000000000001", 200, try fixture("clip-detail")),
        ])
        search(for: "fixture", in: app)
        XCTAssertTrue(app.staticTexts["Nothing found"].waitForExistence(timeout: 10))
        capture("search empty")
        app.buttons["Said in clip"].tap()
        XCTAssertTrue(app.staticTexts["Too many requests"].waitForExistence(timeout: 10))
        app.buttons["Try again"].tap()
        let result = clip(startingWith: "Native contract fixture, Fixture channel", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        XCTAssertTrue(result.label.hasSuffix("Transcript: A fixture phrase"), result.label)
        capture("search results")
        try auditFinding(app)
        result.tap()
        XCTAssertTrue(app.staticTexts["Clipped by Fixture creator"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Going back lost the search")
    }

    /// Searches the real API for a spoken phrase and opens a result.
    func testSearchesLive() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLPR_LIVE"] == "1", "Set TEST_RUNNER_CLPR_LIVE=1 to run")
        let app = XCUIApplication()
        app.launch()
        search(for: "okay", in: app)
        app.buttons["Said in clip"].tap()
        let result = clip(containing: "Transcript: ", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 30))
        sleep(3) // Thumbnails.
        capture("live search")
        result.tap()
        XCTAssertTrue(app.buttons["Watch on Twitch"].waitForExistence(timeout: 10) || app.links["Watch on Twitch"].exists)
    }

    private func search(for text: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons["Search"]
        XCTAssertTrue(tab.waitForExistence(timeout: 20))
        tab.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(text + "\n")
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

    /// Plays a real clip through Twitch and rotates it.
    func testPlaysALiveClip() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CLPR_LIVE"] == "1", "Set TEST_RUNNER_CLPR_LIVE=1 to run")
        let app = XCUIApplication()
        app.launch()
        let first = clip(startingWith: "Number 1, ", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 30))
        first.tap()
        playRotatingIfNeeded(in: app)
        // Twitch shows Play buttons until the clip starts by itself.
        let twitchPlay = app.webViews.buttons["Play"].firstMatch
        XCTAssertTrue(twitchPlay.waitForExistence(timeout: 30))
        XCTAssertTrue(twitchPlay.waitForNonExistence(timeout: 30))
        capture("live player")
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        capture("live player landscape")
        XCTAssertTrue(app.webViews["Twitch player"].exists)
        XCTAssertFalse(twitchPlay.exists, "Rotating restarted or paused the clip")
    }

    private func openFixtureClip(in app: XCUIApplication) {
        let row = clip(fixtureClip, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
    }

    /// Phones narrower than 400 points can only play in landscape.
    private func playRotatingIfNeeded(in app: XCUIApplication) {
        let play = app.buttons["Play clip"]
        if app.frame.width < 400 {
            XCTAssertTrue(app.staticTexts["Turn your phone sideways to play this clip here."].waitForExistence(timeout: 10))
            XCTAssertFalse(play.exists)
            XCUIDevice.shared.orientation = .landscapeLeft
        }
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        capture("ready to play")
        play.tap()
        let player = app.webViews["Twitch player"]
        XCTAssertTrue(player.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(player.frame.width, 400)
        XCTAssertGreaterThanOrEqual(player.frame.height, 300)
    }

    private func launch(_ responses: [(Int, String)], arguments: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        let clip = "GET clips/00000000-0000-4000-8000-000000000001"
        let stubs = responses.map { ["status": $0.0, "body": $0.1] as [String: Any] } + [
            ["route": "\(clip)/tags", "status": 200, "body": #"{"tags": []}"#],
            ["route": "\(clip)/related", "status": 200, "body": #"{"success": true, "data": []}"#],
            ["route": "GET broadcasters/fixture-channel", "status": 200, "body": DiscoveryUITests.creator],
            ["route": "GET broadcasters/fixture-channel/live-status", "status": 200, "body": DiscoveryUITests.offline],
            ["route": "GET games/fixture-category", "status": 200, "body": DiscoveryUITests.category],
        ]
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

    private func clip(containing text: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
}
