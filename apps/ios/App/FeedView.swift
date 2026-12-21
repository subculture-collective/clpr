import SwiftUI

struct FeedView: View {
    let api: APIClient

    var body: some View {
        NavigationStack {
            ClipListView(
                showsRanks: true, emptyTitle: "No clips yet", emptyAdvice: "Pull down to check again.",
                fetch: { try await api.clips(page: $0) }
            )
            .navigationTitle("Hot clips")
            .clipDestination(api: api)
        }
    }
}

extension View {
    func clipDestination(api: APIClient) -> some View {
        navigationDestination(for: Clip.self) { clip in
            ClipDetailView(clip: clip) { try await api.clip(id: clip.id) }
        }
    }
}
