import SwiftUI

struct ClipRow: View {
    let clip: Clip
    let rank: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            thumbnail
            HStack(alignment: .top, spacing: 12) {
                Text("\(rank)")
                    .font(Theme.rank)
                    .foregroundStyle(rank == 1 ? Theme.link : Theme.textTertiary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(clip.title)
                        .font(Theme.title)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(3)
                    Text([clip.broadcasterName, clip.gameName].compactMap(\.self).joined(separator: " · "))
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                    Text("\(views) · \(clip.createdAt, format: .relative(presentation: .named))")
                        .font(Theme.data)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
    }

    private var thumbnail: some View {
        Theme.surface
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                if clip.isNsfw {
                    Text("Mature content").font(Theme.body).foregroundStyle(Theme.textSecondary)
                } else {
                    AsyncImage(url: clip.thumbnailUrl) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Color.clear
                    }
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if let duration = clip.duration {
                    Text(Duration.seconds(duration), format: .time(pattern: .minuteSecond))
                        .font(Theme.data)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.8))
                        .padding(8)
                }
            }
    }

    private var views: String {
        clip.viewCount == 1 ? "1 view" : "\(clip.viewCount.formatted(.number.notation(.compactName))) views"
    }

    private var spokenLabel: String {
        var parts = ["Number \(rank)", clip.title, clip.broadcasterName]
        if let game = clip.gameName { parts.append(game) }
        if clip.isNsfw { parts.append("Mature content") }
        if let duration = clip.duration {
            parts.append(Duration.seconds(duration).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))
        }
        parts.append(views)
        return parts.joined(separator: ", ")
    }
}
