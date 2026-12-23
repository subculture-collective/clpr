import SwiftUI

/// The screens behind "Creator tools".
enum CreatorRoute: Hashable {
    case tools
    case dashboard(creatorID: String)
    case analytics(creatorName: String)
    case countdowns
    case clipRoom(channel: String)
    case webhooks
}

extension Account {
    var isStaff: Bool { role == "admin" || role == "moderator" }
    /// The Twitch account that this person's clips are credited to.
    var creatorID: String? { twitchId?.nonEmpty }
    var hasCreatorTools: Bool { creatorID != nil || isStaff }

    /// Whether the dashboard of `creator` is open to this account.
    func manages(_ creator: String) -> Bool { creatorID == creator || isStaff }
}

struct CreatorToolsView: View {
    @Environment(Session.self) private var session

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if let creatorID = session.account?.creatorID {
                    row(
                        .dashboard(creatorID: creatorID), "Creator dashboard",
                        "Your clips, countdown results, clip packs and analytics."
                    )
                    if let channel = session.account?.username {
                        row(.clipRoom(channel: channel), "Clip room", "Watch the clips your chat posts.")
                    }
                } else {
                    Text("To manage a creator's clips, open their page and tap Manage.")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
                row(.webhooks, "Webhooks", "For developers: hear from clpr when clips change.")
            }
        }
        .background(Theme.background)
        .navigationTitle("Creator tools")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func row(_ route: CreatorRoute, _ title: String, _ detail: String) -> some View {
        NavigationLink(value: route) { LinkRow(title: title, detail: detail) }.buttonStyle(.plain)
        Rectangle().fill(Theme.border).frame(height: 1)
    }
}
