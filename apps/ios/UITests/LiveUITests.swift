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

    func testSignsInWithATestAccount() throws {
        let app = signIn()
        XCTAssertTrue(app.item("Mobile Viewer, @mobile-viewer").waitForExistence(timeout: 20))
        capture("live account")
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

    private func signOut(_ app: XCUIApplication) {
        for _ in 0..<5 where !app.item("Sign out").isHittable { app.swipeUp() }
        app.item("Sign out").tap()
        tap(app.sheets.buttons["Sign out"].firstMatch)
    }

    /// Opens the app as a seeded account, signing in first if needed.
    private func signIn(_ arguments: [String] = [], as account: String? = nil) -> XCUIApplication {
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
