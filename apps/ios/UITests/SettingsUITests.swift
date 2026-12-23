import XCTest

private let settings = #"{"settings": {"profile_visibility": "public", "show_karma_publicly": true}}"#
private let pixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
private let secret = "JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP"

@MainActor
final class SettingsUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testChangesSettingsAndSignsOutEverywhere() throws {
        let account = Accounts.viewer.replacingOccurrences(of: #""role""#, with: #""twitch_id": "42", "role""#)
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("GET auth/me", 200, account),
            Stub("GET users/me/settings", 200, settings),
            Stub("GET users/me/countdowns", 200, #"{"data": {"excluded": false, "featured": true}}"#),
            Stub("GET users/me/countdowns/placements", 200, #"{"data": []}"#),
            Stub("PUT users/me/settings", 200, "{}"),
            Stub("POST auth/logout-all", 200, "{}"),
        ], account: account)
        tap(app.tabBars.buttons["You"])
        tap(app.item("Settings"))
        tap(app.buttons["Only you"])
        let karma = app.switches["Show uppies on your profile"]
        // The switch itself is at the end of the row.
        karma.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(karma.value as? String, "0")
        XCTAssertTrue(app.buttons["Only you"].isSelected)
        capture("settings")
        try audit(app)

        // No audit after scrolling: it reports the text that has gone under the top bar.
        reveal(app.item("Your clips in countdowns"), in: app)
        app.item("Your clips in countdowns").tap()
        XCTAssertTrue(app.switches["Leave my clips out"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        reveal(app.item("Delete account"), in: app)
        capture("settings, further down")
        app.item("Delete account").tap()
        XCTAssertTrue(app.buttons["Email a deletion request"].waitForExistence(timeout: 10))
        capture("delete account")
        try audit(app)
        app.navigationBars.buttons.firstMatch.tap()

        reveal(app.item("Sign out everywhere"), in: app)
        app.item("Sign out everywhere").tap()
        tap(app.sheets.buttons["Sign out"].firstMatch)
        XCTAssertTrue(app.staticTexts["Signed out everywhere."].waitForExistence(timeout: 10))
    }

    func testTurnsOnTwoStepSignIn() throws {
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET users/me/settings", 200, settings),
            Stub("GET auth/mfa/status", 200, #"{"enabled": false, "backup_codes_remaining": 0, "required": false}"#),
            Stub("GET auth/mfa/status", 200, """
            {"enabled": true, "enrolled_at": "2026-12-22T10:00:00Z", "backup_codes_remaining": 10, "required": false}
            """),
            Stub("POST auth/mfa/enroll", 200, """
            {"secret": "\(secret)", "qr_code_url": "data:image/png;base64,\(pixel)", "backup_codes": ["AAAA1111", "BBBB2222"]}
            """),
            Stub("POST auth/mfa/verify-enrollment", 400, #"{"error": "Invalid MFA code"}"#),
            Stub("POST auth/mfa/verify-enrollment", 200, "{}"),
            Stub("GET auth/mfa/trusted-devices", 200, """
            {"devices": [{"id": 4, "device_name": "Firefox on Linux", "trusted_at": "2026-12-01T10:00:00Z", \
            "expires_at": "2027-01-01T10:00:00Z"}]}
            """),
        ], account: Accounts.viewer)
        tap(app.tabBars.buttons["You"])
        tap(app.item("Settings"))
        tap(app.item("Two-step sign-in"))
        XCTAssertTrue(app.buttons["Turn on two-step sign-in"].waitForExistence(timeout: 10))
        capture("two-step off")
        try audit(app)
        app.buttons["Turn on two-step sign-in"].tap()
        XCTAssertTrue(app.staticTexts[secret].waitForExistence(timeout: 10))
        capture("two-step setup")
        try audit(app)

        let field = app.textFields["Code to turn on"]
        let button = app.buttons["Turn on"]
        reveal(field, in: app)
        field.tap()
        field.typeText("111111")
        reveal(button, in: app)
        button.tap()
        XCTAssertTrue(app.staticTexts["That code isn't right. Check it and try again."].waitForExistence(timeout: 10))
        reveal(field, in: app)
        field.tap()
        field.typeText("222222")
        reveal(button, in: app)
        button.tap()
        XCTAssertTrue(app.staticTexts["Firefox on Linux"].waitForExistence(timeout: 10))
        capture("two-step on")
        try audit(app)
    }

    func testOffersInterestsAfterSignInAndShowsStatistics() throws {
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("POST auth/twitch/callback", 200, fixture("auth-session")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("GET recommendations/preferences", 200, """
            {"preferred_topics": [], "preferred_tags": [], "onboarding_completed": false}
            """),
            Stub("GET broadcasters/discover", 200, """
            {"data": {"trending": [{"broadcaster_id": "42", "broadcaster_name": "Fixture Channel", "total_clips": 3}], \
            "rising": [], "new": []}}
            """),
            Stub("GET categories", 200, #"{"categories": [{"id": "00000000-0000-4000-8000-000000000031", "name": "Big plays", "slug": "big-plays"}]}"#),
            Stub("GET tags", 200, #"{"tags": [{"id": "00000000-0000-4000-8000-000000000041", "name": "funny", "slug": "funny", "display_name": "Funny"}]}"#),
            Stub("GET users/me/stats", 404, #"{"error": "user statistics not found"}"#),
            Stub("GET users/00000000-0000-4000-8000-000000000009/reputation", 200, """
            {"karma_points": 1200, "rank": "Member", "trust_score": 5, "engagement_score": 0, \
            "badges": [{"id": "early", "name": "Early adopter", "description": "Joined early", "icon": "⭐"}]}
            """),
        ])
        tap(app.tabBars.buttons["You"])
        tap(app.buttons["Sign in with Twitch"])
        tap(app.buttons["Continue with Twitch"])
        XCTAssertTrue(app.buttons["Funny"].waitForExistence(timeout: 20))
        app.buttons["Funny"].tap()
        XCTAssertTrue(app.buttons["Funny"].isSelected)
        capture("interests")
        try audit(app)
        app.buttons["Skip for now"].tap()

        tap(app.item("Your statistics"))
        XCTAssertTrue(app.item("Rank").waitForExistence(timeout: 10))
        XCTAssertTrue(app.item("No statistics yet").exists)
        capture("statistics")
        try audit(app)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "Missing \(element)")
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
    }
}
