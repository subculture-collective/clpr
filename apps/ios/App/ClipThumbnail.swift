import SwiftUI

struct ClipThumbnail: View {
    let clip: Clip

    var body: some View {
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
}

extension Clip {
    var viewsText: String {
        viewCount == 1 ? "1 view" : "\(viewCount.formatted(.number.notation(.compactName))) views"
    }
}
