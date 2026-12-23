import CryptoKit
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
        tap(app.buttons["Sort: Best"])
        tap(app.buttons["New"])
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 20))
        capture("live newest comments")
        tap(app.buttons["More for Mobile Viewer: \(text)"])
        tap(app.buttons["Delete"])
        tap(app.alerts.buttons["Delete"])
        XCTAssertTrue(app.staticTexts["Deleted by its author"].firstMatch.waitForExistence(timeout: 20))
    }

    /// Undoes both, so the account is left as it was.
    func testVotesAndSavesFromARow() {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        tap(app.tabBars.buttons["Clips"])
        let save = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Save clip, '")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30))
        let title = String(save.label.dropFirst("Save clip, ".count))
        save.tap()
        let saved = app.buttons["Remove from saved clips, \(title)"]
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        let up = app.buttons["Vote up, \(title)"]
        let wasUp = up.isSelected
        up.tap()
        XCTAssertTrue(up.wait(for: \.isSelected, toEqual: !wasUp, timeout: 10))
        sleep(2)
        capture("live row")
        up.tap()
        XCTAssertTrue(up.wait(for: \.isSelected, toEqual: wasUp, timeout: 10))
        saved.tap()
        XCTAssertTrue(app.buttons["Save clip, \(title)"].waitForExistence(timeout: 10))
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

    /// Reads the disposable backend. The saved search is removed again; the API keeps no way
    /// to clear its history.
    func testFindsAndBrowses() {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        tap(app.tabBars.buttons["Search"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("just")
        let suggestion = app.buttons["Just Chatting, Tag"]
        XCTAssertTrue(suggestion.waitForExistence(timeout: 30))
        capture("live suggestions")
        suggestion.tap()
        XCTAssertTrue(app.staticTexts["Categories"].waitForExistence(timeout: 30))
        sleep(2)
        capture("live search")
        if app.buttons["Save search"].exists {
            app.buttons["Save search"].tap()
            tap(app.alerts.buttons["Save"])
        }
        tap(app.buttons["Clear text"])
        let remove = app.buttons["Remove saved search Just Chatting"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Trending searches"].waitForExistence(timeout: 30))
        capture("live search start")
        remove.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 10))

        // The keyboard covers the tab bar until the search is closed.
        tap(app.buttons["Close"])
        tap(app.tabBars.buttons["Browse"])
        tap(app.item("Tags, "))
        XCTAssertTrue(app.staticTexts["Tag groups"].waitForExistence(timeout: 30))
        capture("live tags")
        let group = app.item("Content, ")
        for _ in 0..<8 where !group.isHittable { app.swipeUp() }
        tap(group)
        XCTAssertTrue(app.item("Funny, ").waitForExistence(timeout: 30))
        capture("live tag group")
        for _ in 0..<2 { tap(app.navigationBars.buttons.firstMatch) }
        tap(app.item("Leaderboards, "))
        XCTAssertTrue(app.item("Number 1, ").waitForExistence(timeout: 30))
        capture("live leaderboard")
        app.buttons["Creators"].tap()
        XCTAssertTrue(app.staticTexts["No rankings yet"].waitForExistence(timeout: 30))
        tap(app.navigationBars.buttons.firstMatch)
        tap(app.item("Playlists, "))
        XCTAssertTrue(app.staticTexts["Public playlists"].waitForExistence(timeout: 30))
        sleep(2)
        capture("live playlists")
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

    func testFollowsAndSavesAPreference() throws {
        let app = signIn()
        tap(app.item("Mobile Viewer, @mobile-viewer"))
        XCTAssertTrue(app.staticTexts["@mobile-viewer"].waitForExistence(timeout: 20))
        app.swipeUp()
        tap(app.item("Following, 1 person"))
        tap(app.item("Mobile Friend, @mobile-friend"))
        // Unfollow and follow again, so the account ends as it began.
        tap(app.buttons["Unfollow"])
        tap(app.buttons["Follow"])
        XCTAssertTrue(app.buttons["Unfollow"].waitForExistence(timeout: 20))
        capture("live profile")

        app.launch()
        tap(app.tabBars.buttons["You"])
        tap(app.item("Notifications"))
        XCTAssertTrue(app.item("Mobile Friend replied to your comment").waitForExistence(timeout: 20))
        capture("live notifications")
        tap(app.navigationBars.buttons["Preferences"])
        XCTAssertTrue(app.item("Email notifications").waitForExistence(timeout: 20))
        let marketing = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Marketing")).firstMatch
        for _ in 0..<8 where !marketing.isHittable { app.swipeUp() }
        // Turned on and off again, so the account ends as it began.
        for value in ["1", "0"] {
            marketing.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: marketing)
            waitForExpectations(timeout: 20)
        }
        capture("live preferences")
    }

    /// Leaves a submission waiting for review, which a disposable backend can keep.
    func testSubmitsAClip() throws {
        // A draft left by an earlier run would be typed onto.
        let app = signIn(["-submissionDraft", ""])
        tap(app.item("Submit a clip"))
        let link = app.textFields["Clip link"]
        tap(link)
        link.typeText("https://clips.twitch.tv/clpr-e2e-ios-\(Int(Date().timeIntervalSince1970))")
        XCTAssertTrue(app.item("Candidate submission clpr-e2e-ios").waitForExistence(timeout: 30))
        for _ in 0..<5 where !app.buttons["Submit clip"].isHittable { app.swipeUp() }
        capture("live submit")
        app.buttons["Submit clip"].tap()
        XCTAssertTrue(app.staticTexts["Clip submitted"].waitForExistence(timeout: 30))
        app.buttons["My submissions"].tap()
        XCTAssertTrue(app.item("Candidate submission clpr-e2e-ios").waitForExistence(timeout: 20))
        capture("live submissions")
    }

    /// Uses the second test account, and leaves two-step sign-in off and nobody signed in.
    func testTurnsTwoStepSignInOnAndOff() throws {
        let app = signIn(as: "mobile-friend")
        tap(app.item("Settings"))
        tap(app.item("Two-step sign-in"))
        tap(app.buttons["Turn on two-step sign-in"])
        let key = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[A-Z2-7]{32}'")).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 30))
        let secret = key.label
        enter(totp(secret), into: "Code to turn on", press: "Turn on", in: app)
        let isOn = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Two-step sign-in is on'")).firstMatch
        XCTAssertTrue(isOn.waitForExistence(timeout: 30))
        capture("live two-step on")
        enter(totp(secret), into: "Code to turn off", press: "Turn off", in: app)
        XCTAssertTrue(app.buttons["Turn on two-step sign-in"].waitForExistence(timeout: 30))

        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        signOut(app)
    }

    private func enter(_ code: String, into name: String, press: String, in app: XCUIApplication) {
        let field = app.textFields[name]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        for _ in 0..<8 where !field.isHittable { app.swipeUp() }
        field.tap()
        field.typeText(code)
        for _ in 0..<5 where !app.buttons[press].isHittable { app.swipeUp() }
        app.buttons[press].tap()
    }

    /// The six digits an authenticator app would show now (RFC 6238).
    private func totp(_ secret: String) -> String {
        var buffer = 0
        var bits = 0
        var key: [UInt8] = []
        for letter in secret {
            let value = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".firstIndex(of: letter)!.utf16Offset(in: "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
            buffer = (buffer << 5 | value) & 0xfff
            bits += 5
            if bits >= 8 {
                bits -= 8
                key.append(UInt8(truncatingIfNeeded: buffer >> bits))
            }
        }
        var step = UInt64(Date().timeIntervalSince1970 / 30).bigEndian
        let hash = Array(HMAC<Insecure.SHA1>.authenticationCode(
            for: Data(bytes: &step, count: 8), using: SymmetricKey(data: key)
        ))
        let start = Int(hash[hash.count - 1] & 0xf)
        let number = hash[start..<start + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7fff_ffff
        return String(format: "%06d", number % 1_000_000)
    }

    /// KNIGHTPANTHER16 made one clip on the disposable API; it ends as it began. So does the sign-in,
    /// which other tests expect to be the viewer's.
    func testManagesACreatorsClip() {
        let app = signedIn(as: "mobile-admin")
        defer {
            app.terminate()
            app.launch()
            signOut(app)
        }

        tap(app.tabBars.buttons["Search"])
        let field = app.searchFields.firstMatch
        tap(field)
        field.typeText("Going to the Top\n")
        tap(app.item("Going to the Top"))
        let channel = app.item("Creator, KNIGHTPANTHER16")
        XCTAssertTrue(channel.waitForExistence(timeout: 30))
        for _ in 0..<6 where !channel.isHittable { app.swipeUp() }
        channel.tap()
        tap(app.buttons["Manage"])
        XCTAssertTrue(app.item("Going to the Top").waitForExistence(timeout: 30))
        capture("live dashboard")

        let more = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "More for Going to the Top")).firstMatch
        rename(app, more, deleting: 0, typing: " check")
        tap(more)
        tap(app.buttons["Hide clip"])
        XCTAssertTrue(app.staticTexts["Clip hidden."].waitForExistence(timeout: 30))
        capture("live hidden clip")
        tap(more)
        tap(app.buttons["Show clip"])
        XCTAssertTrue(app.staticTexts["Clip is public again."].waitForExistence(timeout: 30))
        rename(app, more, deleting: " check".count, typing: "")

        app.buttons["Analytics"].tap()
        XCTAssertTrue(app.staticTexts["Top clips"].waitForExistence(timeout: 30))
        capture("live analytics")
    }

    /// Makes a webhook on the disposable API and deletes it again. The clip room can't be opened
    /// there: the test accounts' names are not Twitch channel names.
    func testManagesAWebhook() {
        let app = signedIn(as: "mobile-streamer")
        defer {
            app.terminate()
            app.launch()
            signOut(app)
        }

        tap(app.tabBars.buttons["You"])
        tap(app.item("Creator tools"))
        tap(app.item("Webhooks"))
        tap(app.buttons["Add webhook"])
        let url = app.textFields["Webhook URL"]
        tap(url)
        url.typeText("https://example.com/clpr-ios-check")
        let event = app.switches["clip approved"]
        for _ in 0..<6 where !event.isHittable { app.swipeUp() }
        event.switches.firstMatch.tap()
        app.buttons["Create"].tap()
        tap(app.buttons["I've saved it"])
        let row = app.item("https://example.com/clpr-ios-check")
        tap(row)
        XCTAssertTrue(app.staticTexts["No deliveries yet"].waitForExistence(timeout: 30))
        capture("live webhook")
        let delete = app.buttons["Delete webhook"]
        for _ in 0..<6 where !delete.isHittable { app.swipeUp() }
        delete.tap()
        tap(app.sheets.buttons["Delete webhook"].firstMatch)
        XCTAssertTrue(app.navigationBars["Webhooks"].waitForExistence(timeout: 30))
        XCTAssertTrue(row.waitForNonExistence(timeout: 30))
    }

    private func signedIn(as account: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        signOut(app)
        app.buttons["Sign in with Twitch"].tap()
        let name = app.textFields["Test account"]
        tap(name)
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + account)
        tap(app.buttons["Use a test account"])
        return app
    }

    private func signOut(_ app: XCUIApplication) {
        tap(app.tabBars.buttons["You"])
        if app.buttons["Sign in with Twitch"].waitForExistence(timeout: 5) { return }
        let row = app.item("Sign out")
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        tap(row)
        tap(app.sheets.buttons["Sign out"].firstMatch)
        XCTAssertTrue(app.buttons["Sign in with Twitch"].waitForExistence(timeout: 20))
    }

    /// Changes only the end of the title, so the rest comes back exactly.
    private func rename(_ app: XCUIApplication, _ more: XCUIElement, deleting: Int, typing: String) {
        let title = String(more.label.dropFirst("More for ".count))
        tap(more)
        tap(app.buttons["Rename"])
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "value == %@", title)).firstMatch
        tap(field)
        // The end of the last line.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.9)).tap()
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: deleting) + typing)
        app.buttons["Save"].tap()
        let changed = String(title.dropLast(deleting)) + typing
        XCTAssertTrue(app.buttons["More for \(changed)"].waitForExistence(timeout: 30))
    }

    /// Opens the app as a seeded account, signing in first if needed.
    func signIn(_ arguments: [String] = [], as account: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        tap(app.tabBars.buttons["You"])
        let start = app.buttons["Sign in with Twitch"]
        if !start.waitForExistence(timeout: 5), account != nil {
            signOut(app)
            tap(app.tabBars.buttons["You"])
        }
        if start.waitForExistence(timeout: 5) {
            start.tap()
            if let account {
                let field = app.textFields["Test account"]
                XCTAssertTrue(field.waitForExistence(timeout: 20))
                field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 30) + account)
            }
            tap(app.buttons["Use a test account"])
        }
        return app
    }
}
