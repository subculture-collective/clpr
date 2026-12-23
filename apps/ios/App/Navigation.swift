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
            .navigationDestination(for: OpenedScreen.self) { $0.content }
    }

    /// Opens a screen when `item` is set, and empties it. Unlike with `navigationDestination(item:)`,
    /// the links with values in that screen work. It needs a `ScreenStack` around it.
    func screen<Item: Equatable, Screen: View>(
        item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Screen
    ) -> some View {
        modifier(ScreenOpener(item: item) { AnyView(content($0)) })
    }
}

/// The navigation stack of a tab or a link's sheet.
struct ScreenStack<Root: View>: View {
    @State private var ownScreens = Screens()
    private let givenScreens: Screens?
    private let root: Root

    init(_ screens: Screens? = nil, @ViewBuilder root: () -> Root) {
        givenScreens = screens
        self.root = root()
    }

    var body: some View {
        @Bindable var screens = givenScreens ?? ownScreens
        NavigationStack(path: $screens.path) { root }.environment(screens)
    }
}

/// The screens open in one stack.
@MainActor @Observable
final class Screens {
    var path = NavigationPath()
}

private struct OpenedScreen: Hashable {
    private let id = UUID()
    let content: AnyView

    init(content: AnyView) { self.content = content }
    static func == (one: Self, other: Self) -> Bool { one.id == other.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private struct ScreenOpener<Item: Equatable>: ViewModifier {
    @Binding var item: Item?
    let screen: (Item) -> AnyView
    @Environment(Screens.self) private var screens

    init(item: Binding<Item?>, screen: @escaping (Item) -> AnyView) {
        _item = item
        self.screen = screen
    }

    func body(content: Content) -> some View {
        content.onChange(of: item) { _, opened in
            guard let opened else { return }
            item = nil
            screens.path.append(OpenedScreen(content: screen(opened)))
        }
    }
}
