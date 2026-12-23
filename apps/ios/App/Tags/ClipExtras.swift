import SwiftUI

/// A clip's tags and related clips, under its details. Both are extra: the
/// clip is complete without them, so neither shows anything when it fails.
struct ClipExtras: View {
    let clipID: UUID
    let api: APIClient
    @State private var tags: [ClipTag] = []
    @State private var related: [Clip] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !tags.isEmpty {
                heading("Tags")
                ForEach(tags) { tag in
                    NavigationLink(value: tag) {
                        Text(tag.label)
                            .font(Theme.body)
                            .foregroundStyle(Theme.link)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tag, \(tag.label)")
                }
            }
            if !related.isEmpty {
                heading("Related clips")
                ForEach(related) { clip in
                    NavigationLink(value: clip) { ClipRow(clip: clip, rank: nil) }
                        .buttonStyle(.plain)
                        .padding(.horizontal, -16)
                        .padding(.bottom, 16)
                }
            }
        }
        .task {
            async let foundTags = api.tags(ofClip: clipID)
            async let foundClips = api.clips(relatedTo: clipID)
            if let found = try? await foundTags { tags = found }
            if let found = try? await foundClips { related = found }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Theme.title)
            .foregroundStyle(Theme.textSecondary)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}
