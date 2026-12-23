import SwiftUI

/// A row that opens a screen: text, and optionally a rank and a small picture.
struct LinkRow: View {
    let title: String
    let detail: String?
    var rank: Int?
    /// Nil for rows without a picture; `.some(nil)` keeps its space when the picture is missing.
    var image: URL??
    /// A person's picture: nil for rows about something else, `.some(nil)` for someone without one.
    var portrait: URL??
    /// A few more words under the detail, on two lines at most.
    var note: String?
    /// Draws how much was watched on the picture, as a percentage.
    var watched: Double?
    /// What tapping does, where that's worth saying.
    var prompt: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let rank {
                Text("\(rank)")
                    .font(Theme.rank)
                    .foregroundStyle(rank == 1 ? Theme.link : Theme.textTertiary)
                    .frame(minWidth: 32, alignment: .leading)
            }
            // Large text needs the whole width.
            if let image, !typeSize.isAccessibilitySize {
                Theme.surface
                    .frame(width: 112, height: 63)
                    .overlay {
                        AsyncImage(url: image) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                    }
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if let watched { WatchedBar(percent: watched) }
                    }
            }
            if let portrait, !typeSize.isAccessibilitySize {
                Avatar(url: portrait, name: title)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                if let detail {
                    Text(detail).font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
                if let note {
                    Text(note).font(Theme.body).foregroundStyle(Theme.textSecondary).lineLimit(2)
                }
                if let prompt {
                    Text(prompt).font(Theme.body).foregroundStyle(Theme.link)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([rank.map { "Number \($0)" }, title, detail, note, prompt].compactMap(\.self).joined(separator: ", "))
    }
}
