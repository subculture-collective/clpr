import Foundation
import Testing
@testable import CLPR

struct SearchTests {
    @Test func ignoresBlankTextAndLimitsLength() {
        #expect(ClipSearch(text: " \n", scope: .said) == nil)
        #expect(ClipSearch(text: "  oh no ", scope: .said)?.text == "oh no")
        #expect(ClipSearch(text: String(repeating: "a", count: 300), scope: .said)?.text.count == 200)
    }

    @Test(arguments: [
        ("say \u{E000}oh\u{E001} \u{E000}no\u{E001} now", "say oh no now", ["oh", "no"]),
        ("plain <b>text</b>", "plain <b>text</b>", []),
        ("cut \u{E000}off", "cut off", []),
        ("stray\u{E001} end", "stray end", []),
    ])
    func emphasizesMatches(snippet: String, text: String, matches: [String]) throws {
        let excerpt = try #require(clip(snippet: snippet).excerpt)
        #expect(String(excerpt.characters) == text)
        #expect(excerpt.runs.filter { $0.underlineStyle != nil }.map { String(excerpt[$0.range].characters) } == matches)
    }

    @Test func hasNoExcerptWithoutASnippet() {
        #expect(clip(snippet: nil).excerpt == nil)
        #expect(clip(snippet: "").excerpt == nil)
    }

    private func clip(snippet: String?) -> Clip {
        Clip(
            id: UUID(), twitchClipId: "Clip", twitchClipUrl: URL(string: "https://clips.twitch.tv/Clip")!,
            title: "Clip", creatorName: "Creator", broadcasterName: "Channel", gameName: nil, thumbnailUrl: nil,
            duration: nil, viewCount: 1, voteScore: 0, createdAt: .now, isNsfw: false, transcriptSnippet: snippet
        )
    }
}
