import Foundation

struct Clip: Decodable, Identifiable, Sendable, Hashable {
    let id: UUID
    let twitchClipId: String
    let twitchClipUrl: URL
    let title: String
    let creatorName: String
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

    struct Submitter: Decodable, Sendable, Hashable {
        let username: String
        let displayName: String
    }
}

typealias ClipPage = Page<Clip, Int>

struct ClipResponse: Decodable {
    struct Meta: Decodable { let hasNext: Bool }

    let data: [Clip]
    let meta: Meta
}

struct ClipSearchResponse: Decodable {
    struct Results: Decodable { let clips: [Clip] }
    struct Meta: Decodable { let totalPages: Int }

    let results: Results
    let meta: Meta
}

struct ClipDetail: Decodable {
    let data: Clip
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
