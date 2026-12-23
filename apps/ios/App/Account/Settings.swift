import Foundation

struct PrivacySettings: Codable, Equatable, Sendable {
    /// "public", "followers" or "private".
    var profileVisibility: String
    var showKarmaPublicly: Bool
}

/// What a broadcaster decided about their clips in countdowns.
struct CountdownControls: Decodable, Sendable {
    let excluded: Bool
    let exclusionSource: String?
    let featured: Bool
}

struct MFAStatus: Decodable, Sendable {
    let enabled: Bool
    let enrolledAt: Date?
    let backupCodesRemaining: Int
    /// The account's role needs it.
    let required: Bool
}

/// Secrets: keep them out of logs and saved state.
struct MFAEnrollment: Decodable, Sendable {
    let secret: String
    let qrCodeUrl: String
    let backupCodes: [String]

    /// Opens an authenticator app on this device with the account filled in.
    func authenticatorAddress(account: String) -> URL? {
        var address = URLComponents()
        address.scheme = "otpauth"
        address.host = "totp"
        address.path = "/Clipper:\(account)"
        address.queryItems = [URLQueryItem(name: "secret", value: secret), URLQueryItem(name: "issuer", value: "Clipper")]
        return address.url
    }
}

struct TrustedDevice: Decodable, Identifiable, Sendable {
    let id: Int
    let deviceName: String?
    let expiresAt: Date
}

/// Two-step sign-in and the devices that skip its code.
struct TwoStep: Sendable {
    let status: MFAStatus
    let devices: [TrustedDevice]
}

struct Statistics: Decodable, Sendable {
    let clipsUpvoted: Int
    let clipsDownvoted: Int
    let commentsPosted: Int
    let clipsFavorited: Int
    let searchesPerformed: Int
    let daysActive: Int
    let totalKarmaEarned: Int
    let lastActiveAt: Date?
}

struct Reputation: Decodable, Sendable {
    let karmaPoints: Int
    let rank: String
    let trustScore: Int
    let engagementScore: Int
    let badges: [Badge]?
}

struct Badge: Decodable, Sendable {
    let name: String
    let description: String
    let icon: String
}

/// What someone chose to see more of.
struct Interests: Decodable, Sendable {
    let preferredTopics: [String]?
    let preferredTags: [String]?
    let onboardingCompleted: Bool
}

struct TagChoice: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let displayName: String?
}

extension APIError {
    /// Why a two-step sign-in change didn't happen.
    var twoStepProblem: String {
        switch self {
        case .server(status: 400, _, _): "That code isn't right. Check it and try again."
        case .rateLimited: "Too many tries. \(advice)"
        default: "That didn't work. \(advice)"
        }
    }
}

extension APIClient {
    func privacySettings() async throws -> PrivacySettings {
        struct Answer: Decodable { let settings: PrivacySettings }
        let answer: Answer = try await get("users/me/settings")
        return answer.settings
    }

    func save(_ settings: PrivacySettings) async throws {
        try await send(.put, "users/me/settings", body: settings)
    }

    func countdownControls() async throws -> CountdownControls {
        let found: Envelope<CountdownControls> = try await get("users/me/countdowns")
        return found.data
    }

    func excludeFromCountdowns(_ excluded: Bool) async throws -> CountdownControls {
        let found: Envelope<CountdownControls> = try await send(
            .put, "users/me/countdowns/exclusion", body: ["excluded": excluded]
        )
        return found.data
    }

    func stopFeaturing() async throws -> CountdownControls {
        let found: Envelope<CountdownControls> = try await send(.delete, "users/me/countdowns/feature")
        return found.data
    }

    func twoStep() async throws -> TwoStep {
        let status: MFAStatus = try await get("auth/mfa/status")
        guard status.enabled else { return TwoStep(status: status, devices: []) }
        struct Answer: Decodable { let devices: [TrustedDevice]? }
        let answer: Answer = try await get("auth/mfa/trusted-devices")
        return TwoStep(status: status, devices: answer.devices ?? [])
    }

    func startTwoStep() async throws -> MFAEnrollment {
        try await send(.post, "auth/mfa/enroll")
    }

    func confirmTwoStep(code: String) async throws {
        try await send(.post, "auth/mfa/verify-enrollment", body: ["code": code])
    }

    func newBackupCodes(code: String) async throws -> [String] {
        struct Answer: Decodable { let backupCodes: [String] }
        let answer: Answer = try await send(.post, "auth/mfa/regenerate-backup-codes", body: ["code": code])
        return answer.backupCodes
    }

    func turnOffTwoStep(code: String) async throws {
        try await send(.post, "auth/mfa/disable", body: ["code": code])
    }

    func removeTrustedDevice(_ id: Int) async throws {
        try await send(.delete, "auth/mfa/trusted-devices/\(id)")
    }

    /// Nil until the server has recorded something.
    func statistics() async throws -> Statistics? {
        do {
            let found: Statistics = try await get("users/me/stats")
            return found
        } catch APIError.server(status: 404, _, _) {
            return nil
        }
    }

    func reputation(of user: UUID) async throws -> Reputation {
        try await get("users/\(user.path)/reputation")
    }

    func interests() async throws -> Interests {
        try await get("recommendations/preferences")
    }

    func featuredTopics() async throws -> [Topic] {
        let found: TopicResponse = try await get("categories", query: ["featured": "true"])
        return found.categories ?? []
    }

    func popularTags() async throws -> [TagChoice] {
        struct Answer: Decodable { let tags: [TagChoice]? }
        let answer: Answer = try await get("tags", query: ["sort": "popularity", "limit": "24"])
        return answer.tags ?? []
    }

    /// Changes the topics and tags, and leaves the followed creators as they are.
    func saveInterests(topics: [String], tags: [String]) async throws {
        try await send(.put, "recommendations/preferences", body: ["preferred_topics": topics, "preferred_tags": tags])
    }

    /// The choices after a first sign-in. The API wants at least one.
    func finishOnboarding(creators: [String], topics: [String], tags: [String]) async throws {
        for creator in creators { try await send(.post, "broadcasters/\(creator)/follow") }
        try await send(.post, "recommendations/onboarding", body: [
            "followed_creators": creators, "preferred_topics": topics, "preferred_tags": tags,
        ])
    }
}
