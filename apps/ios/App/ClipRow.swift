import SwiftUI

/// A clip in a list: the row that opens it, and under it what can be done without opening it.
struct ClipCard: View {
    let clip: Clip
    var rank: Int?
    @Environment(Session.self) private var session

    var body: some View {
        let clip = session.current(clip)
        VStack(alignment: .leading, spacing: 0) {
            NavigationLink(value: clip) { ClipRow(clip: clip, rank: rank) }
                .contextMenu { ClipMenu(clip: clip) }
            ClipActions(clip: .constant(clip), subject: clip.title).padding(.horizontal, 16)
        }
        .padding(.bottom, 8)
    }
}

struct ClipRow: View {
    let clip: Clip
    let rank: Int?
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var tags: [ClipTag] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ClipThumbnail(clip: clip)
                .overlay(alignment: .bottom) {
                    if let watched = clip.watchProgress { WatchedBar(percent: watched.progressPercent) }
                }
                .overlay(alignment: .topTrailing) {
                    if clip.isFeatured == true { ThumbnailBadge("Featured") }
                }
                .overlay(alignment: .bottomLeading) {
                    if clip.watchProgress?.completed == true { ThumbnailBadge("Watched") }
                }
            HStack(alignment: .top, spacing: 12) {
                if let rank {
                    Text("\(rank)")
                        .font(Theme.rank)
                        .foregroundStyle(rank == 1 ? Theme.link : Theme.textTertiary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(clip.title)
                        .font(Theme.title)
                        .foregroundStyle(Theme.textPrimary)
                    if let excerpt = clip.excerpt {
                        Text(excerpt).font(Theme.body).foregroundStyle(Theme.textSecondary)
                    }
                    Text([clip.broadcasterName, clip.gameName].compactMap(\.self).joined(separator: " · "))
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                    Text(clip.statsText)
                        .font(Theme.data)
                        .foregroundStyle(Theme.textTertiary)
                    // Very large text already fills the row.
                    if !tags.isEmpty, !typeSize.isAccessibilitySize { tagLine }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .task(id: clip.id) {
            // A tag that only repeats the line above says nothing new.
            let shown = [clip.broadcasterName, clip.gameName ?? ""].map { $0.lowercased() }
            tags = await session.tags(forRowOf: clip.id)
                .filter { !shown.contains($0.label.lowercased()) }
                .sorted { ($0.usageCount ?? 0) > ($1.usageCount ?? 0) }
                .prefix(2).map(\.self)
        }
    }

    /// Both tags, or the first, or neither: whatever fits on one line.
    private var tagLine: some View {
        ViewThatFits(in: .horizontal) {
            Text(tags.map(\.label).joined(separator: " · ")).fixedSize()
            Text(tags[0].label).fixedSize()
            Color.clear.frame(width: 0, height: 0)
        }
        .font(Theme.data)
        .foregroundStyle(Theme.textSecondary)
    }

    private var spokenLabel: String {
        var parts = [clip.title, clip.broadcasterName]
        if let rank { parts.insert("Number \(rank)", at: 0) }
        if let game = clip.gameName { parts.append(game) }
        if clip.isNsfw { parts.append("Mature content") }
        if clip.isFeatured == true { parts.append("Featured") }
        if let watched = clip.watchProgress {
            parts.append(watched.completed ? "Watched" : "\(Int(watched.progressPercent)) percent watched")
        }
        if let duration = clip.duration {
            parts.append(Duration.seconds(duration).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))
        }
        parts += [clip.viewsText, clip.pointsText, clip.commentsText].compactMap(\.self)
        if let excerpt = clip.excerpt { parts.append("Transcript: \(String(excerpt.characters))") }
        if !tags.isEmpty { parts.append("Tags: \(tags.map(\.label).joined(separator: ", "))") }
        return parts.joined(separator: ", ")
    }
}
