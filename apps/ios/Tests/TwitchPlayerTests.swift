import CoreGraphics
import Testing
@testable import CLPR

struct TwitchPlayerTests {
    @Test(arguments: [
        (CGSize(width: 402, height: 700), CGSize(width: 402, height: 300)),
        (CGSize(width: 750, height: 322), CGSize(width: 750, height: 322)),
        (CGSize(width: 800, height: 900), CGSize(width: 800, height: 450)),
        (CGSize(width: 400, height: 300), CGSize(width: 400, height: 300)),
    ])
    func fillsTheWidthWhenItFits(area: CGSize, expected: CGSize) {
        #expect(TwitchPlayer.size(fitting: area) == expected)
    }

    @Test(arguments: [CGSize(width: 399, height: 700), CGSize(width: 750, height: 299)])
    func neverShrinksBelowTwitchsMinimum(area: CGSize) {
        #expect(TwitchPlayer.size(fitting: area) == nil)
    }

    @Test func escapesTheClipIDInThePage() {
        let html = TwitchPlayer.html(clipID: "a\"><script>&parent=evil.test")
        #expect(html.contains("&amp;parent=clpr.tv&amp;"))
        #expect(!html.contains("<script>"))
        #expect(!html.contains("&parent=evil.test"))
        #expect(!html.contains("parent=evil.test\""))
    }
}
