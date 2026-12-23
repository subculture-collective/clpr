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

    @MainActor func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// The accessibility audit, without its contrast and text size checks on navigation bar
    /// buttons: those are the system's own glass, which fails both with white text.
    @MainActor func audit(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
        try app.performAccessibilityAudit { issue in
            let element = issue.element
            if let element, element.elementType == .button, issue.auditType == .contrast || issue.auditType == .dynamicType,
               app.navigationBars.allElementsBoundByIndex.contains(where: { $0.frame.contains(element.frame) }) {
                return true
            }
            XCTFail("\(issue.compactDescription): \(element?.label ?? "unknown element")", file: file, line: line)
            return true
        }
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
    "karma_points": 12, "role": "user", "account_type": "member"}
    """
}
