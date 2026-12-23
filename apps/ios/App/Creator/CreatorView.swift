import SwiftUI

/// The clips that one person made.
struct ClippedByView: View {
    let id: String
    let name: String
    let api: APIClient

    var body: some View {
        ClipList(
            emptyTitle: "No clips here", emptyAdvice: "No clips from this creator yet.",
            header: AnyView(
                Text("Clips made by \(name)")
                    .font(Theme.title)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            ),
            fetch: { [api, id] in try await api.clips(in: .clippedBy(id: id), page: $0) }
        )
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A creator's channel: who they are, whether they're live, and their clips.
struct CreatorView: View {
    let id: String
    let name: String
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var profile: CreatorProfile?
    @State private var live: LiveStatus?
    @State private var standing: CreatorStanding?
    @State private var placements: [CountdownFeature] = []
    @State private var sort = CreatorSort.recent

    var body: some View {
        // Read here, so that its arrival redraws the header inside the list.
        let status = live
        let (rank, places) = (standing, placements)
        Loaded("creators", load: { [api, id] in try await api.creator(id: id) }) { $found in
            PagedList(
                ListCopy(items: "clips", emptyTitle: "No clips yet", emptyAdvice: "\(name) has no public clips right now."),
                header: AnyView(header($found, live: status, standing: rank, placements: places)),
                fetch: { [api, id, sort] in try await api.clips(byCreator: id, sort: sort, page: $0 ?? 1) }
            ) { _, clip in
                ClipCard(clip: clip)
            }
            .id(sort)
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if session.account?.manages(id) == true {
                NavigationLink("Manage", value: CreatorRoute.dashboard(creatorID: id))
            }
        }
        // A creator whose status can't be read is shown as not live.
        .task { live = try? await api.liveStatus(ofCreator: id) }
        // Both are extra; the page is complete without them.
        .task { standing = try? await api.standing(ofCreator: id) }
        .task { if let found = try? await api.countdownFeatures(["broadcaster_id": id]) { placements = found } }
    }

    private func header(
        _ profile: Binding<CreatorProfile>, live: LiveStatus?, standing: CreatorStanding?, placements: [CountdownFeature]
    ) -> some View {
        let creator = profile.wrappedValue
        let following = Binding {
            profile.wrappedValue.isFollowing
        } set: {
            if $0 != profile.wrappedValue.isFollowing { profile.wrappedValue.followerCount += $0 ? 1 : -1 }
            profile.wrappedValue.isFollowing = $0
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Avatar(url: creator.avatarUrl, name: creator.displayName, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(creator.displayName)
                        .font(Theme.title)
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text([
                        creator.followerCount.counted("follower"), creator.totalClips.counted("clip"),
                        creator.totalViews.counted("view"),
                    ].joined(separator: " · "))
                        .font(Theme.data)
                        .foregroundStyle(Theme.textTertiary)
                    let scores = scores(creator, standing)
                    if !scores.isEmpty {
                        Text(scores).font(Theme.data).foregroundStyle(Theme.textTertiary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if let live, live.isLive { liveRow(live, channel: creator.twitchUrl) }
            if let bio = creator.bio, !bio.isEmpty {
                Text(bio).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            ToggleButton.follow(creator.displayName, isOn: following) { [api, id] in
                try await api.follow(creator: id, $0)
            }
            if let url = creator.twitchUrl {
                Link("View on Twitch", destination: url).barControl()
            }
            CountdownFeatures(features: placements)
            Picker("Sort", selection: $sort) {
                ForEach(CreatorSort.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scores(_ creator: CreatorProfile, _ standing: CreatorStanding?) -> String {
        var parts: [String] = []
        if let average = creator.avgVoteScore {
            parts.append("Average score \(average.formatted(.number.precision(.fractionLength(1))))")
        }
        if let standing {
            parts.append("Engagement score \(standing.engagementScore.formatted(.number.precision(.fractionLength(0...1))))")
            parts.append("Rank #\(standing.rank)")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func liveRow(_ live: LiveStatus, channel: URL?) -> some View {
        let text = VStack(alignment: .leading, spacing: 4) {
            Text(live.summary()).font(Theme.title).foregroundStyle(Theme.warning)
            let playing = [live.streamTitle, live.gameName].compactMap(\.self).joined(separator: " · ")
            if !playing.isEmpty { Text(playing).font(Theme.body).foregroundStyle(Theme.textSecondary) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Theme.surface)
        if let channel {
            Link(destination: channel) { text }.accessibilityHint("Opens Twitch")
        } else {
            text
        }
    }
}
