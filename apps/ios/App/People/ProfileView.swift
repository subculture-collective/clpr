import SwiftUI

/// Someone's profile, or the signed-in person's own.
struct ProfileView: View {
    let username: String
    @Environment(Session.self) private var session

    var body: some View {
        let api = session.api
        Loaded("profiles", load: { try await api.profile(username) }) { $profile in
            ProfileContent(profile: $profile)
        }
        // Signing in changes what the profile says about you and them.
        .id(session.account?.id)
        .navigationTitle("@\(username)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

private struct ProfileContent: View {
    @Binding var profile: Profile
    @Environment(Session.self) private var session
    @State private var reputation: Reputation?
    @State private var karma: KarmaBreakdown?
    @State private var isBlocked = false
    @State private var isChangingFollow = false
    @State private var asksToBlock = false
    @State private var report: ReportTarget?
    @State private var isEditing = false
    @State private var saved = 0

    private var isOwn: Bool { profile.id == session.account?.id }

    var body: some View {
        let api = session.api
        let id = profile.id
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                separator
                link("Clips", "\(profile.stats.clipsSubmitted.formatted()) submitted", to: .clips(.submitted, id))
                link("Comments", to: .comments(id))
                link("Activity", to: .activity(id))
                link("Followers", people(profile.followerCount), to: .people(.followers, id))
                link("Following", people(profile.followingCount), to: .people(.following, id))
                if isOwn {
                    link("Upvoted", to: .clips(.upvoted, id))
                    link("Downvoted", to: .clips(.downvoted, id))
                }
                if isOwn { scores }
                badges
            }
        }
        .toolbar { toolbar }
        .sheet(item: $report) { ReportSheet(target: $0) }
        .sheet(isPresented: $isEditing) {
            EditProfileView(profile: profile) { saved += 1 }
        }
        .alert("Block \(profile.displayName)?", isPresented: $asksToBlock) {
            Button("Block", role: .destructive, action: block)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their comments are hidden from you, and you stop following each other.")
        }
        .task(id: saved) {
            // Badges and the karma split are extra; the profile is complete without them.
            reputation = try? await api.reputation(id)
            if isOwn { karma = try? await api.karma(id) }
            if saved > 0, let found = try? await api.profile(profile.username) { profile = found }
            if session.isSignedIn, !isOwn, let found = try? await api.blockedUsers(offset: 0, limit: 100) {
                isBlocked = found.items.contains { $0.id == id }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Avatar(url: profile.avatarUrl.flatMap(URL.init), name: profile.displayName, size: 80)
                Text(profile.displayName)
                    .font(Theme.title)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("@\(profile.username)").font(Theme.data).foregroundStyle(Theme.textTertiary)
                if let reputation { Text(reputation.rank).font(Theme.data).foregroundStyle(Theme.link) }
            }
            if let bio = profile.bio, !bio.isEmpty {
                Text(bio).font(Theme.body).foregroundStyle(Theme.textPrimary)
            }
            if profile.isBanned {
                Text("This user is banned").font(Theme.body).foregroundStyle(Theme.warning)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("\(profile.karmaPoints.formatted()) uppies")
                if let karma {
                    Text("\(karma.clipKarma.formatted()) from clips · \(karma.commentKarma.formatted()) from comments")
                }
                Text("Joined \(profile.createdAt.formatted(date: .abbreviated, time: .omitted))")
            }
            .font(Theme.data)
            .foregroundStyle(Theme.textSecondary)
            socialLinks
            actions
        }
        .padding(16)
    }

    @ViewBuilder private var socialLinks: some View {
        ForEach(profile.links.listed, id: \.name) { item in
            let text = Text("\(item.name): \(item.value)").font(Theme.body)
            if let url = item.url {
                Link(destination: url) {
                    text.foregroundStyle(Theme.link).frame(minHeight: 44).contentShape(.rect)
                }
            } else {
                text.foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if isOwn {
            Button("Edit profile") { isEditing = true }.buttonStyle(.secondary)
        } else if isBlocked {
            Text("You blocked \(profile.displayName).").font(Theme.body).foregroundStyle(Theme.textSecondary)
            Button("Unblock", action: unblock).buttonStyle(.secondary)
        } else if profile.isFollowing {
            Button("Unfollow", action: toggleFollow).buttonStyle(.secondary).disabled(isChangingFollow)
        } else {
            Button("Follow", action: toggleFollow).buttonStyle(.primary).disabled(isChangingFollow)
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu("More", systemImage: "ellipsis") {
                ShareLink(item: Website.user(profile.username))
                if !isOwn {
                    Button("Report", systemImage: "flag") {
                        session.perform("report someone", failure: "Couldn't open the report.") {
                            report = ReportTarget(kind: .user, id: profile.id)
                        }
                    }
                    if isBlocked {
                        Button("Unblock \(profile.displayName)", systemImage: "hand.raised.slash", action: unblock)
                    } else {
                        Button("Block \(profile.displayName)", systemImage: "hand.raised", role: .destructive) {
                            session.perform("block someone", failure: "Couldn't block them.") { asksToBlock = true }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var badges: some View {
        if let found = reputation?.badges, !found.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Badges").font(Theme.title).foregroundStyle(Theme.textSecondary).accessibilityAddTraits(.isHeader)
                ForEach(found) { badge in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(badge.name).font(Theme.title).foregroundStyle(Theme.textPrimary)
                        Text(badge.description).font(Theme.body).foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
        }
    }

    /// How the site scores you. Only shown to you.
    @ViewBuilder private var scores: some View {
        if let reputation, let trust = reputation.trustScore, let engagement = reputation.engagementScore {
            VStack(alignment: .leading, spacing: 4) {
                Text("Reputation").font(Theme.title).foregroundStyle(Theme.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                Text("Trust score: \(trust.formatted())")
                Text("Engagement: \(engagement.formatted())")
                if let stats = reputation.stats {
                    Text("Comments: \(stats.totalComments.formatted())")
                    Text("Votes: \(stats.totalVotesCast.formatted())")
                    Text("Submissions: \(stats.totalClipsSubmitted.formatted())")
                }
            }
            .font(Theme.body)
            .foregroundStyle(Theme.textPrimary)
            .padding(16)
            separator
        }
    }

    private var separator: some View { Rectangle().fill(Theme.border).frame(height: 1) }

    @ViewBuilder private func link(_ title: String, _ detail: String? = nil, to route: PeopleRoute) -> some View {
        NavigationLink(value: route) { LinkRow(title: title, detail: detail) }
            .buttonStyle(.plain)
        separator
    }

    private func people(_ count: Int) -> String { count == 1 ? "1 person" : "\(count.formatted()) people" }

    private func toggleFollow() {
        let api = session.api
        let id = profile.id
        let follows = !profile.isFollowing
        let failure = "Couldn't \(follows ? "follow" : "unfollow") \(profile.displayName)."
        session.perform("follow people", failure: failure) {
            isChangingFollow = true
            defer { isChangingFollow = false }
            set(following: follows)
            do {
                if follows { try await api.follow(id) } else { try await api.unfollow(id) }
            } catch {
                set(following: !follows)
                throw error
            }
        }
    }

    private func set(following: Bool) {
        guard profile.isFollowing != following else { return }
        profile.isFollowing = following
        profile.followerCount += following ? 1 : -1
    }

    private func block() {
        let api = session.api
        let id = profile.id
        session.perform("block someone", failure: "Couldn't block \(profile.displayName).") {
            try await api.block(id)
            isBlocked = true
            set(following: false)
        }
    }

    private func unblock() {
        let api = session.api
        let id = profile.id
        session.perform("manage blocked users", failure: "Couldn't unblock \(profile.displayName).") {
            try await api.unblock(id)
            isBlocked = false
        }
    }
}
