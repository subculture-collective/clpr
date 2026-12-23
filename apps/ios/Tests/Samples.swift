import Foundation
import Testing
@testable import CLPR

/// Suites that use `StubURLProtocol` go in here, because it keeps its responses in one place
/// and tests otherwise run at the same time.
@Suite(.serialized) enum StubbedTests {}

/// A response from docs/openapi/mobile.
func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle(for: FixtureBundle.self).url(forResource: name, withExtension: "json"))
    return try String(contentsOf: url, encoding: .utf8)
}

private final class FixtureBundle {}

extension Clip {
    static func sample(snippet: String? = nil) -> Clip {
        Clip(
            id: UUID(), twitchClipId: "Clip", twitchClipUrl: URL(string: "https://clips.twitch.tv/Clip")!,
            title: "Clip", creatorName: "Creator", broadcasterName: "Channel", broadcasterId: nil, gameName: nil,
            gameId: nil, thumbnailUrl: nil, duration: nil, viewCount: 1, voteScore: 0, commentCount: nil,
            createdAt: .now,
            isNsfw: false, transcriptSnippet: snippet
        )
    }
}
