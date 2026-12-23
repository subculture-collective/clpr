import SwiftUI

struct PeopleView: View {
    let list: FollowList
    let id: UUID
    @Environment(Session.self) private var session

    var body: some View {
        let api = session.api
        PagedList(
            ListCopy(
                items: "people",
                emptyTitle: list == .followers ? "No followers yet" : "Not following anyone yet",
                emptyAdvice: list == .followers ? "People who follow them show up here." : "People they follow show up here."
            ),
            fetch: { [list, id] in try await api.people(list, of: id, page: $0 ?? 1) }
        ) { _, person in
            NavigationLink(value: UserRoute(username: person.username)) { PersonSummary(person: person) }
        }
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Someone in a list: followers, following or blocked.
struct PersonSummary: View {
    let person: Person

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(url: person.avatarUrl, name: person.displayName)
            VStack(alignment: .leading, spacing: 4) {
                Text(person.displayName).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text("@\(person.username)").font(Theme.data).foregroundStyle(Theme.textTertiary)
                if let bio = person.bio, !bio.isEmpty {
                    Text(bio).font(Theme.body).foregroundStyle(Theme.textSecondary).lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct UserCommentsView: View {
    let id: UUID
    @Environment(Session.self) private var session

    var body: some View {
        let api = session.api
        PagedList(
            ListCopy(items: "comments", emptyTitle: "No comments yet", emptyAdvice: "Their comments show up here."),
            fetch: { [id] in try await api.comments(of: id, page: $0 ?? 1) }
        ) { _, comment in
            NavigationLink(value: ClipRoute(id: comment.clipId)) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(comment.content).font(Theme.body).foregroundStyle(Theme.textPrimary).lineLimit(6)
                    Text("\(comment.voteScore) points · \(comment.createdAt, format: .relative(presentation: .named))")
                        .font(Theme.data)
                        .foregroundStyle(Theme.textTertiary)
                    Text("View on clip").font(Theme.title).foregroundStyle(Theme.link)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
        }
        .navigationTitle("Comments")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ActivityView: View {
    let id: UUID
    @Environment(Session.self) private var session

    var body: some View {
        let api = session.api
        PagedList(
            ListCopy(items: "activity", emptyTitle: "No recent activity", emptyAdvice: "What they do shows up here."),
            fetch: { [id] in try await api.activity(of: id, page: $0 ?? 1) }
        ) { _, item in
            if let clip = item.clipId {
                NavigationLink(value: ClipRoute(id: clip)) { row(item) }
            } else if let username = item.targetUser {
                NavigationLink(value: UserRoute(username: username)) { row(item) }
            } else {
                row(item)
            }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ item: ActivityItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.sentence).font(Theme.body).foregroundStyle(Theme.textPrimary)
            if let title = item.clipTitle { Text(title).font(Theme.title).foregroundStyle(Theme.link) }
            Text(item.createdAt, format: .relative(presentation: .named))
                .font(Theme.data)
                .foregroundStyle(Theme.textTertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
