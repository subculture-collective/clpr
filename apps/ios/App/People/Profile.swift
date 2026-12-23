import Foundation

/// Someone in a list: followers, following or blocked.
/// Opens someone's profile.
struct UserRoute: Hashable {
    let username: String
}

/// Opens a clip that only its identifier is known of.
struct ClipRoute: Hashable {
    let id: UUID
}

struct Profile: Decodable, Sendable {
    struct Stats: Decodable, Sendable {
        let clipsSubmitted: Int
    }

    let id: UUID
    let username: String
    let displayName: String
    let avatarUrl: String?
    let bio: String?
    /// JSON inside a string.
    let socialLinks: String?
    let karmaPoints: Int
    let isBanned: Bool
    var followerCount: Int
    let followingCount: Int
    let createdAt: Date
    let stats: Stats
    var isFollowing: Bool

    var links: SocialLinks { SocialLinks(json: socialLinks) }
}

struct SocialLinks: Codable, Equatable, Sendable {
    var twitter: String?
    var twitch: String?
    var discord: String?
    var youtube: String?
    var website: String?

    init() {}

    init(json: String?) {
        let found = json.flatMap { try? JSONDecoder().decode(SocialLinks.self, from: Data($0.utf8)) }
        self = found ?? SocialLinks()
    }

    /// What the profile lists: a name, what was entered, and where it leads.
    var listed: [(name: String, value: String, url: URL?)] {
        let entered: [(String, String?, (String) -> String?)] = [
            ("Website", website, { $0 }),
            ("Twitch", twitch, { "https://www.twitch.tv/\($0)" }),
            ("YouTube", youtube, { "https://www.youtube.com/@\($0)" }),
            ("X", twitter, { "https://x.com/\($0)" }),
            ("Discord", discord, { _ in nil }),
        ]
        return entered.compactMap { name, value, address in
            guard let value, !value.isEmpty else { return nil }
            // People enter either a handle or a whole address. Only web addresses become links.
            let handle = value.hasPrefix("@") ? String(value.dropFirst()) : value
            let text = value.contains("://") ? value : address(handle)
            let url = text.flatMap(URL.init).flatMap { ["http", "https"].contains($0.scheme) ? $0 : nil }
            return (name, value, url)
        }
    }
}

struct Reputation: Decodable, Sendable {
    struct Badge: Decodable, Identifiable, Sendable {
        let id: String
        let name: String
        let description: String
        var icon: String?
    }

    struct Stats: Decodable, Sendable {
        let totalComments: Int
        let totalVotesCast: Int
        let totalClipsSubmitted: Int
    }

    let rank: String
    let badges: [Badge]?
    var karmaPoints: Int?
    var trustScore: Int?
    var engagementScore: Int?
    let stats: Stats?
}

struct KarmaBreakdown: Decodable, Sendable {
    let clipKarma: Int
    let commentKarma: Int
}

struct UserComment: Decodable, Identifiable, Sendable {
    let id: UUID
    let clipId: UUID
    let content: String
    let voteScore: Int
    let createdAt: Date
}

struct ActivityItem: Decodable, Identifiable, Sendable {
    let id: UUID
    let username: String
    let activityType: String
    let clipId: UUID?
    let clipTitle: String?
    let targetUser: String?
    let createdAt: Date

    var sentence: String {
        let did = switch activityType {
        case "clip_submitted": "submitted a clip"
        case "upvote": "upvoted a clip"
        case "downvote": "downvoted a clip"
        case "comment": "commented"
        case "user_followed": targetUser.map { "followed \($0)" } ?? "followed a user"
        case "broadcaster_followed": "followed a creator"
        default: "was active"
        }
        return "\(username) \(did)"
    }
}

enum FollowList: String, Hashable {
    case followers, following

    var title: String { rawValue.capitalized }
}

extension APIClient {
    func profile(_ username: String) async throws -> Profile {
        let found: Envelope<Profile> = try await get("users/by-username/\(username)", query: ["full": "true"])
        return found.data
    }

    func follow(_ id: UUID) async throws { try await send(.post, "users/\(id.path)/follow") }

    func unfollow(_ id: UUID) async throws { try await send(.delete, "users/\(id.path)/follow") }

    func reputation(_ id: UUID) async throws -> Reputation { try await get("users/\(id.path)/reputation") }

    func karma(_ id: UUID) async throws -> KarmaBreakdown {
        struct Answer: Decodable { let breakdown: KarmaBreakdown }
        let found: Answer = try await get("users/\(id.path)/karma", query: ["limit": "1"])
        return found.breakdown
    }

    func clips(of id: UUID, _ kind: ProfileClips, page: Int) async throws -> ClipPage {
        let found: ListEnvelope<Clip> = try await get("users/\(id.path)/\(kind.rawValue)", query: paged(page))
        return found.page(page)
    }

    func comments(of id: UUID, page: Int) async throws -> Page<UserComment, Int> {
        struct Answer: Decodable {
            let comments: [UserComment]?
            let hasMore: Bool
        }
        let found: Answer = try await get("users/\(id.path)/comments", query: paged(page))
        return Page(items: found.comments ?? [], next: found.hasMore ? page + 1 : nil)
    }

    func activity(of id: UUID, page: Int) async throws -> Page<ActivityItem, Int> {
        let found: ListEnvelope<ActivityItem> = try await get("users/\(id.path)/activity", query: paged(page))
        return found.page(page)
    }

    func people(_ list: FollowList, of id: UUID, page: Int) async throws -> Page<Person, Int> {
        let found: ListEnvelope<Person> = try await get("users/\(id.path)/\(list.rawValue)", query: paged(page))
        return found.page(page)
    }

    /// The server replaces both, so an empty bio removes it.
    func updateProfile(displayName: String, bio: String) async throws {
        try await send(.put, "users/me/profile", body: ["display_name": displayName, "bio": bio])
    }

    /// Replaces every link; ones left out are removed.
    func updateSocialLinks(_ links: SocialLinks) async throws {
        try await send(.put, "users/me/social-links", body: links)
    }

    private func paged(_ page: Int) -> [String: String] { ["page": String(page), "limit": "20"] }
}
