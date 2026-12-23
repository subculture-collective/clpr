import SwiftUI

extension View {
    /// The screens that every tab can open. Each feature adds its own beside its views.
    func destinations(api: APIClient) -> some View {
        navigationDestination(for: Clip.self) { ClipDetailView(id: $0.id, clip: $0, api: api) }
            .navigationDestination(for: CountdownClip.self) { ClipDetailView(id: $0.clipId, clip: nil, api: api) }
            .navigationDestination(for: ClipCollection.self) { ClipCollectionView(collection: $0, api: api) }
            .navigationDestination(for: CountdownEdition.self) { CountdownView(edition: $0, api: api) }
            .navigationDestination(for: CommentsRoute.self) { CommentsScreen(clipID: $0.clipID, api: api) }
            .navigationDestination(for: Playback.self) { PlaybackView(playback: $0, api: api) }
            .navigationDestination(for: ClipTag.self) { TagView(tag: $0, api: api) }
            .navigationDestination(for: BrowseView.Section.self) { BrowseSectionView(section: $0, api: api) }
            .navigationDestination(for: DiscoveryList.self) { CollectionView(list: $0, api: api) }
            .navigationDestination(for: TagGroup.self) { TagGroupView(group: $0, api: api) }
            .navigationDestination(for: UserRoute.self) { ProfileView(username: $0.username) }
            .navigationDestination(for: AppLink.self) { AppLinkView(link: $0, api: api) }
            .navigationDestination(for: ClipRoute.self) { ClipDetailView(id: $0.id, clip: nil, api: api) }
            .navigationDestination(for: PeopleRoute.self) { PeopleScreen(route: $0, api: api) }
            .submissionDestinations(api: api)
            .settingsDestinations(api: api)
            .navigationDestination(for: CreatorRoute.self) { route in
                switch route {
                case .tools: CreatorToolsView()
                case .dashboard(let creatorID): CreatorDashboardView(creatorID: creatorID, api: api)
                case .analytics(let name): CreatorAnalyticsView(name: name, api: api)
                case .countdowns:
                    MyCountdownsView(api: api)
                        .navigationTitle("Countdowns")
                        .navigationBarTitleDisplayMode(.inline)
                case .clipRoom(let channel): ClipRoomView(channel: channel, api: api)
                case .webhooks: WebhooksView(api: api)
                }
            }
            .navigationDestination(for: ModerationRoute.self) { ModerationDestination(route: $0, api: api) }
    }
}
