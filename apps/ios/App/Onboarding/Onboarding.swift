import Foundation

/// The three things to pick after signing in for the first time, as on the website.
enum OnboardingStep: Int, CaseIterable {
    case creators, topics, tags

    var title: String {
        switch self {
        case .creators: "Who do you watch?"
        case .topics: "Pick some topics"
        case .tags: "Pick some tags"
        }
    }

    var detail: String {
        switch self {
        case .creators: "Follow the ones you'd watch more of."
        case .topics: "The stuff you'd stop scrolling for."
        case .tags: "Tags say what kind of clip it is. Take the ones you like."
        }
    }
}

struct OnboardingOption: Identifiable, Hashable, Sendable {
    /// What the API is told: a creator's ID, a topic's slug or a tag's ID.
    let id: String
    let title: String
    var detail: String?
    var picture: URL?
}

struct OnboardingPicks: Encodable, Sendable {
    /// The API refuses more than this from one step.
    static let mostPerStep = 10

    var followedCreators: [String] = []
    var preferredTopics: [String] = []
    var preferredTags: [String] = []

    subscript(step: OnboardingStep) -> [String] {
        get {
            switch step {
            case .creators: followedCreators
            case .topics: preferredTopics
            case .tags: preferredTags
            }
        }
        set {
            switch step {
            case .creators: followedCreators = newValue
            case .topics: preferredTopics = newValue
            case .tags: preferredTags = newValue
            }
        }
    }

    var count: Int { followedCreators.count + preferredTopics.count + preferredTags.count }
}

extension APIClient {
    func needsOnboarding() async throws -> Bool {
        struct Preferences: Decodable { let onboardingCompleted: Bool }
        let found: Preferences = try await get("recommendations/preferences")
        return !found.onboardingCompleted
    }

    func onboardingOptions(_ step: OnboardingStep) async throws -> [OnboardingOption] {
        switch step {
        case .creators:
            let found: CreatorResponse = try await get("broadcasters/discover", query: ["limit": "12"])
            var seen: Set<String> = []
            let creators = (found.data.trending + found.data.rising + found.data.new).filter { seen.insert($0.broadcasterId).inserted }
            return creators.prefix(18).map {
                OnboardingOption(
                    id: $0.broadcasterId, title: $0.broadcasterName,
                    detail: $0.twitchCategoryName ?? "Twitch creator", picture: $0.latestClipThumbnail
                )
            }
        case .topics:
            let found: TopicResponse = try await get("categories", query: ["featured": "true"])
            return (found.categories ?? []).map { OnboardingOption(id: $0.slug, title: $0.name, detail: $0.description) }
        case .tags:
            let found: TagResponse = try await get("tags", query: ["sort": "popularity", "limit": "24"])
            return (found.tags ?? []).map { OnboardingOption(id: $0.id.uuidString.lowercased(), title: $0.label) }
        }
    }

    /// Follows the creators, then saves the picks for the recommendations.
    func completeOnboarding(_ picks: OnboardingPicks) async throws {
        for creator in picks.followedCreators { try await follow(creator: creator, true) }
        try await send(.post, "recommendations/onboarding", body: picks)
    }
}
