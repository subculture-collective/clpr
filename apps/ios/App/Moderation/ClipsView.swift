import SwiftUI

private struct Removal: Encodable {
    let isRemoved = true
    let removedReason: String
}

extension APIClient {
    /// Takes a clip off clpr. The API has no way to bring it back.
    func remove(clip id: UUID, reason: String) async throws {
        try await send(
            .put, "clips/\(id.path)", body: Removal(removedReason: reason.isEmpty ? "Removed by a moderator" : reason)
        )
    }
}

/// The flagged clips, and every other clip to search and remove.
struct ModeratedClipsView: View {
    enum Which: String, CaseIterable {
        case flagged = "Flagged"
        case all = "All clips"
    }

    let api: APIClient
    @State private var which = Which.flagged

    var body: some View {
        VStack(spacing: 0) {
            SegmentPicker(title: "Show", choice: $which) { $0.rawValue }
            switch which {
            case .flagged: ReviewQueueView(api: api, only: "clip")
            case .all: ClipSearchView(api: api)
            }
        }
        .background(Theme.background)
        .navigationTitle("Clip moderation")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ClipSearchView: View {
    let api: APIClient
    @State private var text = ""
    @State private var search: SearchRequest?
    @State private var removed: Set<UUID> = []
    @State private var removing: Clip?

    var body: some View {
        VStack(spacing: 0) {
            SearchField(prompt: "Search clips", text: $text) { search = SearchRequest(text: text, type: .clips) }
                .onChange(of: text) { if text.isEmpty { search = nil } }
            PagedList(
                ListCopy(items: "clips", emptyTitle: "No clips found", emptyAdvice: "Check the spelling or try fewer words."),
                fetch: { [api, search] in try await api.clips(matching: search, page: $0 ?? 1) }
            ) { _, clip in
                if !removed.contains(clip.id) {
                    VStack(spacing: 0) {
                        NavigationLink(value: clip) { ClipRow(clip: clip, rank: nil).padding(.bottom, 16) }.buttonStyle(.plain)
                        Button("Remove clip") { removing = clip }
                            .buttonStyle(.secondary)
                            .accessibilityLabel("Remove \(clip.title)")
                            .padding([.horizontal, .bottom], 16)
                    }
                }
            }
            .id(search)
        }
        .sheet(item: $removing) { clip in
            RemoveClipSheet(clip: clip) { removed.insert(clip.id) }
        }
    }
}

extension APIClient {
    /// Every clip, newest first, or the ones a search finds.
    func clips(matching search: SearchRequest?, page: Int) async throws -> Page<Clip, Int> {
        guard let search else { return try await clips(page: page) }
        let found = try await self.search(search, page: page)
        let clips = found.items.compactMap { if case .clip(let clip) = $0 { clip } else { nil } }
        return Page(items: clips, next: found.next)
    }
}

private struct RemoveClipSheet: View {
    let clip: Clip
    let done: () -> Void
    @Environment(Session.self) private var session
    @State private var reason = ""

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "Remove clip", action: "Remove", failure: "Couldn't remove the clip", isComplete: true,
                save: {
                    try await session.api.remove(clip: clip.id, reason: reason.trimmed)
                    session.show("Clip removed.")
                    session.moderationVersion += 1
                    done()
                }
            ) {
                Section {
                    Text(clip.title).font(Theme.title)
                    FormField("Reason (optional)", text: $reason, limit: 500, isLong: true)
                } footer: {
                    FormNote("It disappears from clpr for everyone. You can't bring it back.")
                }
            }
        }
    }
}
