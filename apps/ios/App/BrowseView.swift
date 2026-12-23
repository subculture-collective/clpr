import SwiftUI

struct BrowseView: View {
    enum Section: String, CaseIterable, Identifiable {
        case countdowns = "Daily countdowns"
        case playlists = "Playlists"
        case collections = "Collections"
        case creators = "Creators"
        case categories = "Categories"
        case tags = "Tags"
        case topics = "Topics"
        case leaderboards = "Leaderboards"

        var id: Self { self }

        var group: String {
            switch self {
            case .countdowns, .playlists, .collections: "Watch"
            case .creators, .categories, .tags, .topics: "Find"
            case .leaderboards: "Rankings"
            }
        }

        var summary: String {
            switch self {
            case .countdowns: "The clips that drew views fastest each day."
            case .playlists: "Sets of clips to watch in order."
            case .collections: "Clips put together around creators, topics and moments."
            case .creators: "Who is trending, who is live and who just showed up."
            case .categories: "Clips by the game or category being streamed."
            case .tags: "What is trending, what is popular and every group of tags."
            case .topics: "Clips by what they're about, whatever the category."
            case .leaderboards: "Who leads in uppies, engagement and creators."
            }
        }
    }

    let api: APIClient

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Section.allCases) { section in
                        if section == Section.allCases.first(where: { $0.group == section.group }) {
                            ListHeading(section.group)
                        }
                        NavigationLink(value: section) { LinkRow(title: section.rawValue, detail: section.summary) }
                            .buttonStyle(.plain)
                        Rectangle().fill(Theme.border).frame(height: 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Browse")
            .destinations(api: api)
        }
    }
}

/// The list behind one of Browse's entries. Other tabs open some of them too.
struct BrowseSectionView: View {
    let section: BrowseView.Section
    let api: APIClient

    var body: some View {
        list
            .navigationTitle(section.rawValue)
            .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var list: some View {
        switch section {
        case .countdowns:
            PagedList(
                ListCopy(items: "countdowns", emptyTitle: "No countdowns yet", emptyAdvice: "Pull down to check again."),
                section: \.day, fetch: { try await api.countdowns(before: $0) }
            ) { _, edition in
                NavigationLink(value: edition) {
                    LinkRow(
                        title: edition.title,
                        detail: edition.clips.first.map { "#\($0.position): \($0.title) · \($0.broadcasterName)" }
                            ?? "Its clips are no longer available.",
                        image: .some(edition.clips.first?.thumbnailUrl)
                    )
                }
            }
        case .playlists:
            PagedList(
                ListCopy(items: "playlists", emptyTitle: "No playlists yet", emptyAdvice: "Pull down to check again."),
                section: \.heading, fetch: { try await api.playlistListings(page: $0 ?? 1) }
            ) { _, listing in
                let playlist = listing.playlist
                NavigationLink(value: playlist.collection) {
                    LinkRow(
                        title: playlist.title,
                        detail: [playlist.clipCount.counted("clip"), playlist.description?.nonEmpty]
                            .compactMap(\.self).joined(separator: " · "),
                        image: .some(playlist.image)
                    )
                }
            }
        case .collections:
            CollectionsView(api: api)
        case .creators:
            PagedList(
                ListCopy(items: "creators", emptyTitle: "No creators to rank yet", emptyAdvice: "Pull down to check again."),
                section: \.heading, fetch: { (_: Int?) in Page(items: try await api.creators(), next: nil) }
            ) { _, listing in
                NavigationLink(value: listing.creator.collection) {
                    LinkRow(
                        title: listing.creator.broadcasterName,
                        detail: listing.liveDetail
                            ?? [listing.creator.totalClips.counted("clip"), listing.creator.twitchCategoryName]
                            .compactMap(\.self).joined(separator: " · "),
                        image: .some(listing.creator.latestClipThumbnail)
                    )
                }
            }
        case .categories:
            PagedList(
                ListCopy(items: "categories", emptyTitle: "No categories yet", emptyAdvice: "Pull down to check again."),
                fetch: { try await api.categories(page: $0 ?? 1) }
            ) { _, category in
                NavigationLink(value: category.collection) {
                    LinkRow(title: category.name, detail: category.recentClipCount.counted("recent clip"))
                }
            }
        case .tags:
            TagDirectoryView(api: api)
        case .leaderboards:
            LeaderboardsView(api: api)
        case .topics:
            PagedList(
                ListCopy(items: "topics", emptyTitle: "No topics yet", emptyAdvice: "Pull down to check again."),
                fetch: { (_: Int?) in Page(items: try await api.topics(), next: nil) }
            ) { _, topic in
                NavigationLink(value: topic.collection) { LinkRow(title: topic.name, detail: topic.description) }
            }
        }
    }
}

struct ClipCollectionView: View {
    let collection: ClipCollection
    let api: APIClient

    var body: some View {
        switch collection.source {
        case .creator(let id): CreatorView(id: id, name: collection.title, api: api)
        case .category(let id): CategoryView(twitchID: id, name: collection.title, api: api)
        case .clippedBy(let id): ClippedByView(id: id, name: collection.title, api: api)
        case .playlist(let id): PlaylistView(id: id, title: collection.title, api: api)
        case .topic(let slug): TopicView(slug: slug, name: collection.title, api: api)
        }
    }
}

/// Where a clip or a creator has placed in a daily countdown. Shows nothing until one has.
struct CountdownFeatures: View {
    let features: [CountdownFeature]

    var body: some View {
        if !features.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Featured in countdown")
                    .font(Theme.title)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                ForEach(features.prefix(3), id: \.self) { feature in
                    NavigationLink(value: feature.edition) { Text(feature.title).barControl() }
                        .buttonStyle(.plain)
                }
                if features.count > 3 {
                    Text("and \(features.count - 3) more").font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Counts down from the lowest rank to number 1. Ranks have gaps where a clip is gone.
struct CountdownView: View {
    let edition: CountdownEdition
    let api: APIClient
    @State private var playback: Playback?
    @State private var isGathering = false
    @Environment(Session.self) private var session

    var body: some View {
        PagedList(
            ListCopy(
                items: "clips", emptyTitle: "No clips left",
                emptyAdvice: "The clips in this countdown are no longer available."
            ),
            section: { _ in heading },
            header: edition.clips.isEmpty ? nil : AnyView(playButton),
            fetch: { (_: Int?) in
                Page(items: try await api.countdown(day: edition.editionDate, series: edition.seriesSlug).clips.sorted { $0.position > $1.position }, next: nil)
            }
        ) { _, clip in
            NavigationLink(value: clip) {
                LinkRow(title: clip.title, detail: clip.broadcasterName, rank: clip.position, image: .some(clip.thumbnailUrl))
            }
        }
        .navigationTitle(edition.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $playback) { PlaybackView(playback: $0, api: api) }
    }

    private var playButton: some View {
        Button(isGathering ? "Loading clips" : "Play countdown") { Task { await play() } }
            .buttonStyle(.primary)
            .disabled(isGathering)
            .padding(16)
    }

    private func play() async {
        isGathering = true
        defer { isGathering = false }
        do {
            let clips = try await api.countdownClips(edition)
            if clips.isEmpty {
                session.show("The clips in this countdown are no longer available.", isProblem: true)
            } else {
                playback = Playback(title: edition.title, clips: clips)
            }
        } catch {
            session.show(error, "Couldn't play the countdown.")
        }
    }

    private var heading: String {
        guard edition.clips.count < edition.size else { return edition.day }
        return "\(edition.day) · \(edition.clips.count) of \(edition.size) still available"
    }
}
