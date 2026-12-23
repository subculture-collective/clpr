import Foundation

/// One notification. Foundation already has a `Notification`.
struct InboxItem: Decodable, Identifiable, Sendable {
    let id: UUID
    let type: String
    let title: String
    let message: String
    /// A path on the website, or a whole address.
    let link: String?
    var isRead: Bool
    let createdAt: Date
    let sourceDisplayName: String?

    /// Where tapping it leads. `ownUsername` is who it was sent to.
    func destination(ownUsername: String) -> InboxDestination? {
        guard let link, link.hasPrefix("https://") || link.hasPrefix("/") && !link.hasPrefix("//"),
              let url = URL(string: link, relativeTo: Website.home)?.absoluteURL else { return nil }
        if link == "/profile" { return .screen(.user(ownUsername)) }
        return AppLink(url).map(InboxDestination.screen) ?? .web(url)
    }

    var symbol: String {
        switch type {
        case "reply", "clip_comment": "bubble.left"
        case "mention": "at"
        case "vote_milestone", "clip_view_threshold", "clip_vote_threshold": "chart.line.uptrend.xyaxis"
        case "badge_earned": "rosette"
        case "rank_up": "arrow.up.circle"
        case "favorited_clip_comment": "star"
        case "content_removed": "trash"
        case "warning": "exclamationmark.triangle"
        case "ban": "nosign"
        case "submission_approved": "checkmark.circle"
        case "submission_rejected": "xmark.circle"
        default: "bell"
        }
    }
}

enum InboxDestination: Hashable {
    case screen(AppLink), web(URL)
}

enum InboxFilter: String, CaseIterable, Identifiable {
    case all, unread, read

    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// A preference is a switch or a word. They are sent back as they came,
/// as the server turns off any switch that is left out.
enum PreferenceValue: Codable, Equatable, Sendable {
    case isOn(Bool)
    case text(String)

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self = if let isOn = try? container.decode(Bool.self) {
            .isOn(isOn)
        } else {
            .text(try container.decode(String.self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .isOn(let value): try container.encode(value)
        case .text(let value): try container.encode(value)
        }
    }
}

/// Keyed as the API names them, like "notify_replies".
typealias NotificationPreferences = [String: PreferenceValue]

extension APIClient {
    func notifications(_ filter: InboxFilter, page: Int) async throws -> Page<InboxItem, Int> {
        struct Answer: Decodable {
            let notifications: [InboxItem]?
            let hasMore: Bool
        }
        let found: Answer = try await get("notifications", query: [
            "filter": filter.rawValue, "page": String(page), "limit": "20",
        ])
        return Page(items: found.notifications ?? [], next: found.hasMore ? page + 1 : nil)
    }

    func unreadNotifications() async throws -> Int {
        struct Answer: Decodable { let unreadCount: Int }
        let found: Answer = try await get("notifications/count")
        return found.unreadCount
    }

    func markRead(notification id: UUID) async throws { try await send(.put, "notifications/\(id.path)/read") }

    func markAllNotificationsRead() async throws { try await send(.put, "notifications/read-all") }

    func delete(notification id: UUID) async throws { try await send(.delete, "notifications/\(id.path)") }

    func notificationPreferences() async throws -> NotificationPreferences {
        try await get("notifications/preferences")
    }

    func update(_ preferences: NotificationPreferences) async throws {
        try await send(.put, "notifications/preferences", body: preferences)
    }

    func resetNotificationPreferences() async throws -> NotificationPreferences {
        struct Answer: Decodable { let preferences: NotificationPreferences }
        let found: Answer = try await send(.post, "notifications/preferences/reset")
        return found.preferences
    }
}

extension Session {
    /// For the badge. It asks when the app comes forward and when the list is opened, not on a timer.
    func refreshUnread() async {
        guard isSignedIn, let count = try? await api.unreadNotifications(), isSignedIn else { return }
        unread = count
    }
}
