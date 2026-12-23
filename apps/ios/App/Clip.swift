import Foundation

struct Clip: Decodable, Identifiable, Sendable, Hashable {
    let id: UUID
    let twitchClipId: String
    /// The clip's page where it came from, which is a file's address for an uploaded clip.
    let twitchClipUrl: URL?
    var title: String
    let creatorName: String
    /// Twitch's identifier of whoever made the clip.
    var creatorId: String?
    let broadcasterName: String
    let broadcasterId: String?
    let gameName: String?
    /// Twitch's category identifier.
    let gameId: String?
    let thumbnailUrl: URL?
    let duration: Double?
    let viewCount: Int
    var voteScore: Int
    let createdAt: Date
    let isNsfw: Bool
    /// A transcript excerpt, on search results only. U+E000 and U+E001 surround each match.
    let transcriptSnippet: String?
    var commentCount: Int?
    /// 1 or -1 when the person signed in has voted.
    var userVote: Int?
    var isFavorited: Bool?
    /// Who added it to clpr, on a clip's own page only.
    var submittedBy: Submitter?
    /// "twitch", "external" for a clip from another site, or "upload".
    var sourceType: String?
    /// The other site, like "youtube".
    var sourcePlatform: String?
    /// Where clpr serves an uploaded clip from. It can lack the scheme and host.
    var videoUrl: URL?
    /// An uploaded clip has this in place of `duration`.
    var durationSeconds: Double?

    struct Submitter: Decodable, Sendable, Hashable {
        let username: String
        let displayName: String
    }
    /// On the creator dashboard only.
    var isHidden: Bool?
}

extension Clip {
    /// How long it is, wherever it came from.
    var length: Double? { duration ?? durationSeconds }

    enum Player: Hashable {
        /// Twitch's own, by the clip's name there.
        case twitch(String)
        /// A file that clpr serves.
        case video(URL)
        /// It only plays on the site it came from.
        case elsewhere
    }

    var player: Player {
        if let videoUrl { return .video(videoUrl) }
        return ["external", "upload"].contains(sourceType) ? .elsewhere : .twitch(twitchClipId)
    }

    /// The site it came from, or nil for a clip that was uploaded to clpr.
    var origin: String? {
        switch (sourceType, sourcePlatform) {
        case ("upload", _): nil
        case ("external", "youtube"), ("external", "youtube_shorts"): "YouTube"
        case ("external", "tiktok"): "TikTok"
        case ("external", "kick"): "Kick"
        case ("external", _): "its own site"
        default: "Twitch"
        }
    }
}

typealias ClipPage = Page<Clip, Int>

struct ClipResponse: Decodable {
    struct Meta: Decodable { let hasNext: Bool }

    let data: [Clip]
    let meta: Meta
}

struct ClipDetail: Decodable {
    let data: Clip
}

extension KeyedDecodingContainer {
    /// The API sends an empty text for some addresses it doesn't have, which `URL` refuses.
    /// Decoding that isn't written out by hand finds this before the standard library's own.
    func decodeIfPresent(_ type: URL.Type, forKey key: Key) throws -> URL? {
        try decodeIfPresent(String.self, forKey: key).flatMap { URL(string: $0) }
    }
}

extension JSONDecoder {
    /// Decodes snake_case keys and RFC 3339 dates with or without fractional seconds.
    static var clpr: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            let plain = Date.ISO8601FormatStyle()
            let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            if let date = (try? plain.parse(text)) ?? (try? fractional.parse(text)) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an RFC 3339 date")
        }
        return decoder
    }
}
