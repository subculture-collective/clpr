import SwiftUI

extension View {
    /// The screens that every tab can open. Each feature adds its own beside its views.
    func destinations(api: APIClient) -> some View {
        navigationDestination(for: Clip.self) { ClipDetailView(id: $0.id, clip: $0, api: api) }
            .navigationDestination(for: CountdownClip.self) { ClipDetailView(id: $0.clipId, clip: nil, api: api) }
            .navigationDestination(for: ClipCollection.self) { ClipCollectionView(collection: $0, api: api) }
            .navigationDestination(for: CountdownEdition.self) { CountdownView(edition: $0, api: api) }
            .submissionDestinations(api: api)
            .settingsDestinations(api: api)
    }
}
