import Foundation

/// A named set of clips that has its own screen.
struct ClipCollection: Hashable {
    enum Source: Hashable {
        case creator(id: String)
        /// The clips that one person made, whichever channel they show.
        case clippedBy(id: String)
        case category(id: String)
        case topic(slug: String)
        case playlist(id: UUID)
    }

    let title: String
    let source: Source
}

struct Topic: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let slug: String
    let description: String?

    var collection: ClipCollection { .init(title: name, source: .topic(slug: slug)) }
}

struct ClipTopic: Decodable, Identifiable, Sendable {
    let topicId: UUID
    let topicName: String
    let topicSlug: String

    var id: UUID { topicId }
    var collection: ClipCollection { .init(title: topicName, source: .topic(slug: topicSlug)) }
}

/// A Twitch category, usually a game.
struct Category: Decodable, Identifiable, Sendable {
    let id: UUID
    let twitchGameId: String
    let name: String
    let recentClipCount: Int

    var collection: ClipCollection { .init(title: name, source: .category(id: twitchGameId)) }
}

struct Creator: Decodable, Sendable {
    let broadcasterId: String
    let broadcasterName: String
    let totalClips: Int
    let latestClipThumbnail: URL?
    let twitchCategoryName: String?

    var collection: ClipCollection { .init(title: broadcasterName, source: .creator(id: broadcasterId)) }
}

/// One place in the creator index. A creator can appear under several headings.
struct CreatorListing: Identifiable, Sendable {
    enum Rail: String {
        case trending = "Moving now"
        case rising = "On the rise"
        case new = "Fresh faces"
    }

    let heading: String
    let creator: Creator
    /// The audience and stream title, for someone who is live.
    var liveDetail: String?

    var id: String { "\(heading)/\(creator.broadcasterId)" }
}

struct LiveCreator: Decodable, Sendable {
    let broadcasterId: String
    let userName: String?
    let userLogin: String?
    let streamTitle: String?
    let viewerCount: Int

    var listing: CreatorListing {
        let creator = Creator(
            broadcasterId: broadcasterId, broadcasterName: userName ?? userLogin ?? broadcasterId,
            totalClips: 0, latestClipThumbnail: nil, twitchCategoryName: nil
        )
        let title = streamTitle.flatMap { $0.isEmpty ? nil : $0 }
        let detail = [viewerCount.counted("viewer"), title].compactMap(\.self).joined(separator: " · ")
        return CreatorListing(heading: "Live right now", creator: creator, liveDetail: detail)
    }
}

/// A playlist under its heading in Browse.
struct PlaylistListing: Identifiable, Sendable {
    let heading: String
    let playlist: Playlist

    var id: UUID { playlist.id }
}

/// One day's ranking of clips. It says nothing about a video: the API doesn't
/// report whether an edition was published on YouTube.
struct CountdownEdition: Decodable, Identifiable, Hashable, Sendable {
    /// A calendar day without a time zone, like "2026-11-16".
    let editionDate: String
    let seriesSlug: String
    let seriesName: String
    /// How many clips were ranked. `clips` has fewer once some were removed.
    let size: Int
    let clips: [CountdownClip]

    var id: String { "\(editionDate)/\(seriesSlug)" }
    var title: String { "Top \(size): \(seriesName)" }

    var day: String { editionDate.asDay }
}

extension String {
    /// A date like "2026-11-16" for reading.
    var asDay: String { asDay(.long) }

    func asDay(_ style: Date.FormatStyle.DateStyle) -> String {
        guard let date = try? Date.ISO8601FormatStyle().year().month().day().parse(self) else { return self }
        return date.formatted(Date.FormatStyle(date: style, time: .omitted, timeZone: .gmt))
    }
}

/// One place that a clip or a creator took in a daily countdown.
struct CountdownFeature: Decodable, Hashable, Sendable {
    let editionDate: String
    let seriesSlug: String
    let seriesName: String
    let position: Int
    let clipId: UUID

    var title: String { "#\(position) · \(seriesName) · \(editionDate.asDay(.abbreviated))" }
    var edition: AppLink { .countdown(day: editionDate, series: seriesSlug) }
}

struct CountdownClip: Decodable, Identifiable, Hashable, Sendable {
    let position: Int
    let clipId: UUID
    let title: String
    let broadcasterName: String
    let thumbnailUrl: URL?

    var id: UUID { clipId }
}

struct Playlist: Decodable, Identifiable, Sendable {
    /// The API leaves most clip fields empty here, so this isn't a `Clip`.
    struct Preview: Decodable, Hashable, Sendable {
        let thumbnailUrl: URL?
        let isNsfw: Bool
    }

    let id: UUID
    let title: String
    let description: String?
    let visibility: PlaylistVisibility
    let clipCount: Int
    var likeCount: Int?
    let previewClips: [Preview]?

    /// How many clips it has, and how many people like it once any do.
    var counts: [String] {
        [clipCount.counted("clip"), likeCount.flatMap { $0 > 0 ? $0.counted("like") : nil }].compactMap(\.self)
    }

    var collection: ClipCollection { .init(title: title, source: .playlist(id: id)) }
    var image: URL? { previewClips?.first { !$0.isNsfw && $0.thumbnailUrl != nil }?.thumbnailUrl }
}

// MARK: Responses. The API sends null for some empty lists.

struct TopicResponse: Decodable { let categories: [Topic]? }

struct TopicClips: Decodable {
    let clips: [Clip]?
    let hasMore: Bool
}

struct PlaylistResponse: Decodable {
    let data: [Playlist]
    let meta: ClipResponse.Meta
}

struct PlaylistClips: Decodable {
    struct Contents: Decodable { let clips: [Clip]? }

    let data: Contents
    let meta: ClipResponse.Meta
}

struct ClipTopicResponse: Decodable { let topics: [ClipTopic] }

struct CategoryResponse: Decodable {
    let games: [Category]?
    let hasMore: Bool
}

struct CreatorResponse: Decodable {
    struct Rails: Decodable {
        let trending: [Creator]
        let rising: [Creator]
        let new: [Creator]

        subscript(rail: CreatorListing.Rail) -> [Creator] {
            switch rail {
            case .trending: trending
            case .rising: rising
            case .new: new
            }
        }
    }

    let data: Rails
}

struct CountdownResponse: Decodable {
    struct Meta: Decodable { let nextBefore: String? }

    let data: [CountdownEdition]
    let meta: Meta
}

struct CountdownDetail: Decodable { let data: CountdownEdition }
