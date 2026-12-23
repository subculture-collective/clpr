import SwiftUI

/// Picks one clip from the newest ones, or from what a search finds.
struct ClipPicker: View {
    let heading: String
    let api: APIClient
    let choose: (Clip) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var search: SearchRequest?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SearchField(prompt: "Search clips", text: $text) { search = SearchRequest(text: text, type: .clips) }
                    .onChange(of: text) { if text.isEmpty { search = nil } }
                PagedList(
                    ListCopy(items: "clips", emptyTitle: "No clips found", emptyAdvice: "Check the spelling or try fewer words."),
                    fetch: { [api, search] in try await api.clips(matching: search, page: $0 ?? 1) }
                ) { _, clip in
                    Button {
                        dismiss()
                        choose(clip)
                    } label: {
                        LinkRow(title: clip.title, detail: clip.byline, image: .some(clip.picture))
                    }
                    .buttonStyle(.plain)
                }
                .id(search)
            }
            .background(Theme.background)
            .navigationTitle(heading)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}
