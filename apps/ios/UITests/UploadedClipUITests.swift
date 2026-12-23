import XCTest

/// Clips that Twitch's player can't show.
@MainActor
final class UploadedClipUITests: XCTestCase {
    private let route = "GET clips/00000000-0000-4000-8000-000000000001"

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testSendsAYouTubeClipToYouTube() throws {
        let clip = try clip(#""source_type": "external", "source_platform": "youtube""#)
        let app = try launch([Stub(feed()), Stub(route, 200, clip)])
        tap(app.item("Number 1, Native contract fixture"))
        XCTAssertTrue(app.staticTexts["This clip only plays on YouTube."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Watch on YouTube"].exists || app.links["Watch on YouTube"].exists)
        XCTAssertFalse(app.buttons["Play clip"].exists)
        capture("youtube clip")
        try audit(app)
    }

    func testPlaysAnUploadUpright() throws {
        let clip = try clip(#""source_type": "upload", "video_url": "https://clpr.invalid/clip.mp4""#)
        let app = try launch([Stub(feed()), Stub(route, 200, clip)])
        tap(app.item("Number 1, Native contract fixture"))
        // Twitch's player would ask to turn the phone first.
        tap(app.buttons["Play clip"])
        let failure = app.staticTexts["This video didn't play. Check your connection and try again."]
        XCTAssertTrue(failure.waitForExistence(timeout: 30))
        XCTAssertFalse(app.item("Watch on").exists)
        capture("upload failed")
        try audit(app)
    }

    private func clip(_ fields: String) throws -> String {
        try fixture("clip-detail")
            .replacingOccurrences(of: #""source_type": "twitch","#, with: fields + ",")
            .replacingOccurrences(of: #""source_platform": "twitch","#, with: "")
    }
}
