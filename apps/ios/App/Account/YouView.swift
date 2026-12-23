import SwiftUI

struct YouView: View {
    @Environment(Session.self) private var session
    @State private var asksToSignOut = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let account = session.account {
                        NavigationLink(value: UserRoute(username: account.username)) { header(account) }
                            .buttonStyle(.plain)
                    } else {
                        invitation
                    }
                    separator
                    if session.isSignedIn {
                        NavigationLink(value: PeopleRoute.notifications) {
                            LinkRow(title: "Notifications", detail: session.unread > 0 ? "\(session.unread) unread" : nil)
                        }
                        .buttonStyle(.plain)
                        separator
                    }
                    if session.account?.hasCreatorTools == true {
                        NavigationLink(value: CreatorRoute.tools) {
                            LinkRow(title: "Creator tools", detail: "Manage clips and see how they're doing.")
                        }
                        .buttonStyle(.plain)
                        separator
                    }
                    if session.account?.canModerate == true {
                        NavigationLink(value: ModerationRoute.home) {
                            LinkRow(title: "Moderation", detail: "Review queue, submissions and more.")
                        }
                        .buttonStyle(.plain)
                        separator
                    }
                    SubmissionLinks()
                    SettingsLinks()
                    separator
                    if session.isSignedIn {
                        NavigationLink(value: PeopleRoute.blocked) {
                            LinkRow(title: "Blocked users", detail: nil)
                        }
                        .buttonStyle(.plain)
                        separator
                    }
                    NavigationLink { HelpView(api: session.api) } label: {
                        LinkRow(title: "Help and privacy", detail: "Contact us, and see what this app sends.")
                    }
                    .buttonStyle(.plain)
                    if session.isSignedIn {
                        separator
                        Button { asksToSignOut = true } label: { LinkRow(title: "Sign out", detail: nil) }
                            .buttonStyle(.plain)
                            .confirmationDialog("Sign out of clpr?", isPresented: $asksToSignOut, titleVisibility: .visible) {
                                Button("Sign out", role: .destructive) { Task { await session.signOut() } }
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("You")
            .destinations(api: session.api)
        }
        .task { await session.refreshAccount() }
    }

    private var separator: some View { Rectangle().fill(Theme.border).frame(height: 1) }

    private func header(_ account: Account) -> some View {
        HStack(spacing: 16) {
            Avatar(url: account.avatarUrl, name: account.displayName, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(account.displayName).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text("@\(account.username)").font(Theme.data).foregroundStyle(Theme.textTertiary)
                if let karma = account.karmaPoints {
                    Text("\(karma.formatted()) uppies").font(Theme.data).foregroundStyle(Theme.textTertiary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var invitation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sign in to vote, comment, and keep clips and playlists.")
                .font(Theme.body)
                .foregroundStyle(Theme.textSecondary)
            Button("Sign in with Twitch") { session.prompt = .init(purpose: nil, action: nil) }
                .buttonStyle(.primary)
        }
        .padding(16)
    }
}
