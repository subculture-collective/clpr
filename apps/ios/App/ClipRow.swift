import SwiftUI

struct ClipRow: View {
    let clip: Clip
    let rank: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ClipThumbnail(clip: clip)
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
                    Text("\(clip.viewsText) · \(clip.createdAt, format: .relative(presentation: .named))")
                        .font(Theme.data)
                        .foregroundStyle(Theme.textTertiary)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    private var spokenLabel: String {
        var parts = [clip.title, clip.broadcasterName]
        if let rank { parts.insert("Number \(rank)", at: 0) }
        if let game = clip.gameName { parts.append(game) }
        if clip.isNsfw { parts.append("Mature content") }
        if let duration = clip.duration {
            parts.append(Duration.seconds(duration).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))
        }
        parts.append(clip.viewsText)
        if let excerpt = clip.excerpt { parts.append("Transcript: \(String(excerpt.characters))") }
        return parts.joined(separator: ", ")
    }
}
