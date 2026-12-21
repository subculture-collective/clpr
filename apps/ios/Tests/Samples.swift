import Foundation
@testable import CLPR

extension Clip {
    static func sample(snippet: String? = nil) -> Clip {
        Clip(
            id: UUID(), twitchClipId: "Clip", twitchClipUrl: URL(string: "https://clips.twitch.tv/Clip")!,
            title: "Clip", creatorName: "Creator", broadcasterName: "Channel", broadcasterId: nil, gameName: nil,
            gameId: nil, thumbnailUrl: nil, duration: nil, viewCount: 1, voteScore: 0, createdAt: .now,
            isNsfw: false, transcriptSnippet: snippet
        )
    }
}
