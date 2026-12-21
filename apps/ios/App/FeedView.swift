import SwiftUI

struct FeedView: View {
    let api: APIClient

    var body: some View {
        NavigationStack {
            ClipList(
                showsRanks: true, emptyTitle: "No clips yet", emptyAdvice: "Pull down to check again.",
                fetch: { try await api.clips(page: $0) }
            )
            .navigationTitle("Hot clips")
            .destinations(api: api)
        }
    }
}

extension View {
    /// The screens that every tab can open.
    func destinations(api: APIClient) -> some View {
        navigationDestination(for: Clip.self) { ClipDetailView(id: $0.id, clip: $0, api: api) }
            .navigationDestination(for: CountdownClip.self) { ClipDetailView(id: $0.clipId, clip: nil, api: api) }
            .navigationDestination(for: ClipCollection.self) { ClipCollectionView(collection: $0, api: api) }
            .navigationDestination(for: CountdownEdition.self) { CountdownView(edition: $0, api: api) }
    }
}
