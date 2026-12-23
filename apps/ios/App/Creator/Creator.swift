import Foundation

struct CreatorProfile: Decodable, Sendable {
    let broadcasterId: String
    let displayName: String
    let avatarUrl: URL?
    let bio: String?
    let twitchUrl: URL?
    let totalClips: Int
    var followerCount: Int
    let totalViews: Int
    var isFollowing: Bool
    var avgVoteScore: Double?
}

/// Where a creator ranks among the first hundred by engagement.
struct CreatorStanding: Sendable {
    let rank: Int
    let engagementScore: Double
}

struct LiveStatus: Decodable, Sendable {
    let isLive: Bool
    let streamTitle: String?
    let gameName: String?
    let viewerCount: Int
    let startedAt: Date?

    /// "Live now · 1,200 viewers · 2 hr, 5 min".
    func summary(now: Date = .now) -> String {
        var parts = ["Live now", "\(viewerCount.formatted()) viewer\(viewerCount == 1 ? "" : "s")"]
        if let startedAt, now > startedAt {
            let elapsed = Duration.seconds(now.timeIntervalSince(startedAt))
            parts.append(elapsed.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
        }
        return parts.joined(separator: " · ")
    }
}

enum CreatorSort: String, CaseIterable, Sendable {
    case recent = "Recent"
    case popular = "Popular"
    case trending = "Trending"

    var query: String { rawValue.lowercased() }
}

extension APIClient {
    func standing(ofCreator id: String) async throws -> CreatorStanding? {
        struct Entry: Decodable {
            let broadcasterId: String
            let engagementScore: Double
        }
        let found: ListEnvelope<Entry> = try await get("broadcasters/rankings", query: ["limit": "100"])
        guard let index = found.data?.firstIndex(where: { $0.broadcasterId == id }), let entry = found.data?[index]
        else { return nil }
        return CreatorStanding(rank: index + 1, engagementScore: entry.engagementScore)
    }

    func creator(id: String) async throws -> CreatorProfile {
        try await get("broadcasters/\(id)")
    }

    func liveStatus(ofCreator id: String) async throws -> LiveStatus {
        try await get("broadcasters/\(id)/live-status")
    }

    func clips(byCreator id: String, sort: CreatorSort, page: Int) async throws -> ClipPage {
        struct Response: Decodable {
            struct Meta: Decodable { let totalPages: Int }

            let data: [Clip]?
            let meta: Meta
        }
        let found: Response = try await get(
            "broadcasters/\(id)/clips", query: ["sort": sort.query, "page": String(page), "limit": "20"]
        )
        return ClipPage(items: found.data ?? [], next: page < found.meta.totalPages ? page + 1 : nil)
    }

    func follow(creator id: String, _ follows: Bool) async throws {
        try await send(follows ? .post : .delete, "broadcasters/\(id)/follow")
    }
}
