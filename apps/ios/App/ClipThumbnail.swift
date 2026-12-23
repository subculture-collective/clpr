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
                    ThumbnailBadge(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                }
            }
    }
}

/// A few words on a corner of a picture.
struct ThumbnailBadge: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Theme.data)
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.8))
            .padding(8)
    }
}

/// How much of a clip was watched, along the foot of its picture. The words with it say the same.
struct WatchedBar: View {
    let percent: Double

    var body: some View {
        GeometryReader { area in
            Theme.action.frame(width: area.size.width * min(max(percent / 100, 0), 1))
        }
        .frame(height: 4)
        .background(.black.opacity(0.6))
        .accessibilityHidden(true)
    }
}

extension Clip {
    var viewsText: String { viewCount.counted("view") }
    var pointsText: String? { voteScore == 0 ? nil : voteScore.counted("point") }
    var commentsText: String? { (commentCount ?? 0) == 0 ? nil : commentCount?.counted("comment") }

    /// Views, points, comments and age. Points and comments are left out while there are none.
    var statsText: String {
        [viewsText, pointsText, commentsText, createdAt.formatted(.relative(presentation: .named))]
            .compactMap(\.self).joined(separator: " · ")
    }
}

extension Int {
    /// "1 clip" or "1.2K clips".
    func counted(_ noun: String) -> String {
        "\(formatted(.number.notation(.compactName))) \(noun)\(abs(self) == 1 ? "" : "s")"
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
