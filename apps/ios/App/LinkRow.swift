import SwiftUI

/// A row that opens a screen: text, and optionally a rank and a small picture.
struct LinkRow: View {
    let title: String
    let detail: String?
    var rank: Int?
    /// Nil for rows without a picture; `.some(nil)` keeps its space when the picture is missing.
    var image: URL??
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
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                if let detail {
                    Text(detail).font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([rank.map { "Number \($0)" }, title, detail].compactMap(\.self).joined(separator: ", "))
    }
}
