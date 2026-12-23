import XCTest

@MainActor
final class AccountUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testSignsInWithACodeAndOutAgain() throws {
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("POST auth/twitch/callback", 200, fixture("auth-mfa-required")),
            Stub("POST auth/mfa/verify-login", 401, #"{"error": "Invalid code"}"#),
            Stub("POST auth/mfa/verify-login", 200, fixture("auth-session")),
            Stub("GET auth/me", 200, Accounts.viewer),
            Stub("POST auth/logout", 200, "{}"),
        ])
        tap(app.tabBars.buttons["You"])
        XCTAssertTrue(app.buttons["Sign in with Twitch"].waitForExistence(timeout: 10))
        capture("signed out")
        try audit(app)
        app.buttons["Sign in with Twitch"].tap()
        XCTAssertTrue(app.buttons["Continue with Twitch"].waitForExistence(timeout: 10))
        capture("sign in")
        try audit(app)
        app.buttons["Continue with Twitch"].tap()

        let code = app.textFields["Code"]
        tap(code)
        code.typeText("000000\n")
        XCTAssertTrue(app.staticTexts["That code isn't right. Check it and try again."].waitForExistence(timeout: 10))
        capture("wrong code")
        try audit(app)
        code.tap()
        code.typeText("\n")
        XCTAssertTrue(app.item("Fixture viewer, @viewer, 12 uppies").waitForExistence(timeout: 10))
        capture("signed in")
        try audit(app)

        app.item("Sign out").tap()
        tap(app.sheets.buttons["Sign out"].firstMatch)
        XCTAssertTrue(app.tabBars.buttons["You"].waitForExistence(timeout: 10))
        app.tabBars.buttons["You"].tap()
        XCTAssertTrue(app.buttons["Sign in with Twitch"].waitForExistence(timeout: 10))
    }

    func testSaysWhenTheSessionEnds() throws {
        let app = try launch([
            Stub(fixture("clips-populated")),
            Stub("GET auth/me", 401, #"{"error": "expired"}"#),
            Stub("POST auth/refresh", 401, #"{"error": "revoked"}"#),
        ], account: Accounts.viewer)
        XCTAssertTrue(app.staticTexts["Your session ended. Sign in again to continue."].waitForExistence(timeout: 20))
        XCTAssertTrue(app.item("Number 1, Native contract fixture").waitForExistence(timeout: 10))
        capture("session ended")
    }
}
