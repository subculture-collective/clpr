import Foundation

struct Clip: Decodable, Identifiable, Sendable, Hashable {
    let id: UUID
    let twitchClipId: String
    let twitchClipUrl: URL
    let title: String
    let creatorName: String
    let broadcasterName: String
    let gameName: String?
    let thumbnailUrl: URL?
    let duration: Double?
    let viewCount: Int
    let voteScore: Int
    let createdAt: Date
    let isNsfw: Bool
    /// A transcript excerpt, on search results only. U+E000 and U+E001 surround each match.
    let transcriptSnippet: String?
}

struct ClipPage: Decodable, Sendable {
    struct Meta: Decodable, Sendable {
        let page: Int
        let hasNext: Bool
    }

    let data: [Clip]
    let meta: Meta
}

struct ClipSearchPage: Decodable, Sendable {
    struct Results: Decodable, Sendable { let clips: [Clip] }
    struct Meta: Decodable, Sendable {
        let page: Int
        let totalPages: Int
    }

    let results: Results
    let meta: Meta
}

struct ClipDetail: Decodable, Sendable {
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
