import SwiftUI

/// The screens reached from the You tab and from a profile. They are values because a screen
/// opened with `NavigationLink { }` ignores the value links inside it.
enum PeopleRoute: Hashable {
    case notifications, blocked
    case clips(ProfileClips, UUID)
    case comments(UUID)
    case activity(UUID)
    case people(FollowList, UUID)
}

/// The raw value is the end of the address the clips come from.
enum ProfileClips: String, Hashable {
    case submitted = "clips"
    case upvoted, downvoted

    var title: String { self == .submitted ? "Clips" : rawValue.capitalized }
    var emptyTitle: String { self == .submitted ? "No clips submitted yet" : "No \(rawValue) clips" }
    var emptyAdvice: String {
        self == .submitted ? "Clips they submit show up here." : "Clips you \(rawValue.dropLast()) show up here."
    }
}

struct PeopleScreen: View {
    let route: PeopleRoute
    let api: APIClient

    var body: some View {
        // What you reach from a profile is a detail screen, like a clip.
        content.toolbar(route == .notifications || route == .blocked ? .automatic : .hidden, for: .tabBar)
    }

    @ViewBuilder private var content: some View {
        switch route {
        case .notifications: NotificationsView(api: api)
        case .blocked: BlockedUsersView()
        case .clips(let kind, let id):
            ClipList(emptyTitle: kind.emptyTitle, emptyAdvice: kind.emptyAdvice) {
                try await api.clips(of: id, kind, page: $0)
            }
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
        case .comments(let id): UserCommentsView(id: id)
        case .activity(let id): ActivityView(id: id)
        case .people(let list, let id): PeopleView(list: list, id: id)
        }
    }
}
