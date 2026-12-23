import SwiftUI

struct BrowseView: View {
    enum Section: String, CaseIterable, Identifiable {
        case countdowns = "Daily countdowns"
        case playlists = "Playlists"
        case creators = "Creators"
        case categories = "Categories"
        case topics = "Topics"

        var id: Self { self }

        var summary: String {
            switch self {
            case .countdowns: "The clips that drew views fastest each day."
            case .playlists: "Sets of clips to watch in order."
            case .creators: "Who is trending, who is climbing and who just showed up."
            case .categories: "Clips by the game or category being streamed."
            case .topics: "Clips by what they're about, whatever the category."
            }
        }
    }

    let api: APIClient

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Section.allCases) { section in
                        NavigationLink(value: section) { LinkRow(title: section.rawValue, detail: section.summary) }
                            .buttonStyle(.plain)
                        Rectangle().fill(Theme.border).frame(height: 1)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .navigationTitle("Browse")
            .navigationDestination(for: Section.self) { section in
                list(of: section)
                    .navigationTitle(section.rawValue)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .destinations(api: api)
        }
    }

    @ViewBuilder private func list(of section: Section) -> some View {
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
                fetch: { try await api.playlists(page: $0 ?? 1) }
            ) { _, playlist in
                NavigationLink(value: playlist.collection) {
                    LinkRow(
                        title: playlist.title,
                        detail: [playlist.clipCount.counted("clip"), playlist.description?.nonEmpty]
                            .compactMap(\.self).joined(separator: " · "),
                        image: .some(playlist.image)
                    )
                }
            }
        case .creators:
            PagedList(
                ListCopy(items: "creators", emptyTitle: "No creators to rank yet", emptyAdvice: "Pull down to check again."),
                section: \.rail.rawValue, fetch: { (_: Int?) in Page(items: try await api.creators(), next: nil) }
            ) { _, listing in
                NavigationLink(value: listing.creator.collection) {
                    LinkRow(
                        title: listing.creator.broadcasterName,
                        detail: [listing.creator.totalClips.counted("clip"), listing.creator.twitchCategoryName]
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
    @Environment(Session.self) private var session

    var body: some View {
        if case .playlist(let id) = collection.source {
            PlaylistView(id: id, title: collection.title, api: api)
        } else {
            clips
        }
    }

    private var clips: some View {
        ClipList(
            emptyTitle: "No clips here", emptyAdvice: "\(collection.title) has no public clips right now.",
            fetch: { [source = collection.source] in try await api.clips(in: source, page: $0) }
        )
        .navigationTitle(collection.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if case .creator(let id) = collection.source, session.account?.manages(id) == true {
                NavigationLink("Manage", value: CreatorRoute.dashboard(creatorID: id))
            }
        }
    }
}

/// Counts down from the lowest rank to number 1. Ranks have gaps where a clip is gone.
struct CountdownView: View {
    let edition: CountdownEdition
    let api: APIClient

    var body: some View {
        PagedList(
            ListCopy(
                items: "clips", emptyTitle: "No clips left",
                emptyAdvice: "The clips in this countdown are no longer available."
            ),
            section: { _ in heading },
            fetch: { (_: Int?) in
                Page(items: try await api.countdown(edition).clips.sorted { $0.position > $1.position }, next: nil)
            }
        ) { _, clip in
            NavigationLink(value: clip) {
                LinkRow(title: clip.title, detail: clip.broadcasterName, rank: clip.position, image: .some(clip.thumbnailUrl))
            }
        }
        .navigationTitle(edition.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var heading: String {
        guard edition.clips.count < edition.size else { return edition.day }
        return "\(edition.day) · \(edition.clips.count) of \(edition.size) still available"
    }
}
