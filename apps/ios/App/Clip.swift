import Foundation

struct Clip: Decodable, Identifiable, Sendable, Hashable {
    let id: UUID
    let twitchClipId: String
    let twitchClipUrl: URL
    let title: String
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
    var isFeatured: Bool?
    /// How many people have saved it.
    var favoriteCount: Int?
    /// How far the person signed in got, once they have watched some of it.
    var watchProgress: Progress?
    var sourceMetadata: SourceMetadata?
    /// Who added it to clpr, on a clip's own page only.
    var submittedBy: Submitter?

    /// Only what says where an uploaded clip came from. Anything that doesn't read as that is ignored.
    struct SourceMetadata: Decodable, Sendable, Hashable {
        let archive: ArchiveSource?

        private enum CodingKeys: String, CodingKey { case archive = "archiveProvenance" }

        init(from decoder: any Decoder) {
            let values = try? decoder.container(keyedBy: CodingKeys.self)
            archive = try? values?.decode(ArchiveSource.self, forKey: .archive)
        }
    }

    /// The passage of an archive's recording that a clip was cut from, as the archive declared it.
    struct ArchiveSource: Decodable, Sendable, Hashable {
        struct Archive: Decodable, Sendable, Hashable { let name: String }
        struct Passage: Decodable, Sendable, Hashable {
            let url: URL
            let startMs: Int
            let endMs: Int
        }

        let archive: Archive
        let passage: Passage

        var title: String { "\(archive.name) passage, \(Self.time(passage.startMs))–\(Self.time(passage.endMs))" }

        /// "1:02.5"
        private static func time(_ milliseconds: Int) -> String {
            String(format: "%d:%04.1f", milliseconds / 60_000, Double(milliseconds % 60_000) / 1000)
        }
    }

    struct Progress: Decodable, Sendable, Hashable {
        let progressPercent: Double
        let completed: Bool
    }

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
