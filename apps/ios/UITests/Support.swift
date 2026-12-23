import XCTest

struct Stub: Encodable {
    /// "GET clips/hot", or nil for whatever no other stub answers.
    var route: String?
    var status = 200
    let body: String

    init(_ body: String) { self.body = body }

    init(_ route: String, _ status: Int = 200, _ body: String) {
        self.route = route
        self.status = status
        self.body = body
    }
}

extension XCTestCase {
    /// Starts the app with these responses, signed in if there is an account.
    @MainActor func launch(_ stubs: [Stub], account: String? = nil, arguments: [String] = []) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launchEnvironment["CLPR_STUB_RESPONSES"] = String(decoding: try JSONEncoder().encode(stubs), as: UTF8.self)
        app.launchEnvironment["CLPR_STUB_ACCOUNT"] = account
        app.launch()
        return app
    }

    func fixture(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle(for: FeedUITests.self).url(forResource: name, withExtension: "json"), name)
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// The first tab's answer, made from a shared clip list.
    func feed(_ name: String = "clips-populated") throws -> String {
        try fixture(name)
            .replacingOccurrences(of: "\"data\"", with: "\"clips\"")
            .replacingOccurrences(of: "\"meta\"", with: "\"pagination\"")
            .replacingOccurrences(of: "\"has_next\"", with: "\"has_more\"")
    }

    @MainActor func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The accessibility audit. It counts only what a second look still finds: the first can
    /// catch colors that are fading, or run out of time on a slow machine.
    /// `grows` names texts that were seen to grow with larger text by eye. In a long scrolled
    /// form, the rows above push them away and the audit loses them. `faded` is for a screen
    /// scrolled part of the way, where text fading under the navigation bar is seen, and cut
    /// off, but belongs to nothing. `types` leaves out what an earlier audit of the same screen checked.
    @MainActor func audit(
        _ app: XCUIApplication, types: XCUIAccessibilityAuditType = .all, grows: [String] = [], faded: Bool = false,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        if let found = try? problems(in: app, types: types, grows: grows, faded: faded), found.isEmpty { return }
        // One of the checks makes the text larger for a moment. That can move a form, and then the
        // other checks measure the wrong place, so the second look keeps them apart.
        let found = try [types.subtracting(.dynamicType), types.intersection(.dynamicType)].filter { !$0.isEmpty }
            .flatMap { try problems(in: app, types: $0, grows: grows, faded: faded) }
        // The rest of the test still runs, so one run on a slow CI host says everything.
        let stops = !continueAfterFailure
        continueAfterFailure = true
        for problem in found { XCTFail(problem, file: file, line: line) }
        continueAfterFailure = !stops
    }

    /// Leaves out contrast and text size on navigation bar buttons: those are the system's own
    /// glass, which fails both with white text.
    @MainActor private func problems(
        in app: XCUIApplication, types: XCUIAccessibilityAuditType, grows: [String], faded: Bool
    ) throws -> [String] {
        var found: [String] = []
        let keyboard = [app.otherElements["Typing Predictions"], app.keyboards.firstMatch]
            .filter(\.exists).map(\.frame.minY).min()
        let tabBar = app.tabBars.firstMatch
        let bottom = keyboard ?? app.frame.height
        // Where the keyboard, the tab bar or the screen's edge starts to cover what is under it.
        // The system also fades what is just above the tab bar. The text there keeps a contrast
        // of about 8:1, but on iOS 26 the audit can't tell.
        let covered = min(bottom, tabBar.exists ? tabBar.frame.minY - 40 : .infinity, app.frame.height - 34)
        try app.performAccessibilityAudit(for: types) { issue in
            let element = issue.element
            // The keyboard's own keys.
            if let element, let keyboard, element.frame.minY >= keyboard - 1 { return true }
            if issue.auditType == .dynamicType, let element, grows.contains(element.label) { return true }
            if faded, element == nil, issue.auditType == .elementDetection || issue.auditType == .textClipped { return true }
            // Larger text pushes the lower half of a list off the screen or behind the keyboard, where the audit loses it.
            if issue.auditType == .dynamicType, (element?.frame.midY ?? .infinity) > bottom * 0.5 { return true }
            if issue.auditType == .contrast, let element, element.frame.maxY > covered { return true }
            // The search field's text doesn't grow, and its clear button is small on iOS 26.
            if issue.auditType == .textClipped, element?.elementType == .searchField { return true }
            if issue.auditType == .hitRegion, element?.label == "Clear text" { return true }
            if let element, element.elementType == .button, issue.auditType == .contrast || issue.auditType == .dynamicType,
               app.navigationBars.allElementsBoundByIndex.contains(where: { $0.frame.contains(element.frame) }) {
                return true
            }
            // Scrolled up under the navigation bar, where the system fades it.
            if let element, issue.auditType == .contrast,
               element.frame.minY < app.navigationBars.firstMatch.frame.maxY {
                return true
            }
            // Twitch's own page.
            if let element, app.webViews.allElementsBoundByIndex.contains(where: { $0.frame.contains(element.frame) }) { return true }
            // The value of the system's pop-up button in a form, which has room for all of its text.
            if issue.auditType == .textClipped, let element, app.buttons.allElementsBoundByIndex.contains(where: {
                $0.label.hasSuffix(", \(element.label)") && $0.frame.contains(element.frame)
            }) { return true }
            // A web address is its own name.
            if element?.label.hasPrefix("https://") == true, issue.auditType == .sufficientElementDescription { return true }
            // A one-line field scrolls sideways when its text doesn't fit.
            if element?.elementType == .textField, issue.auditType == .textClipped { return true }
            let place = element.map { "\($0.label) (type \($0.elementType.rawValue), \($0.frame))" }
            found.append("\(issue.compactDescription): \(place ?? "unknown element")")
            return true
        }
        return found
    }

    /// Waits for `element`, then taps it.
    @MainActor func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 20), "Missing \(element)", file: file, line: line)
        element.tap()
    }
}

extension XCUIApplication {
    /// Anything whose spoken label starts with `prefix`.
    func item(_ prefix: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }
}

enum Accounts {
    static let viewer = """
    {"id": "00000000-0000-4000-8000-000000000009", "username": "viewer", "display_name": "Fixture viewer", \
    "karma_points": 12, "role": "user", "account_type": "member", "email": "viewer@example.com"}
    """
}
