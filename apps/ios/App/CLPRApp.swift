import SwiftUI

@main
struct CLPRApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var session = Session(api: .live())

    init() {
        Theme.applyNavigationBar()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(session)
                .task { await session.watch() }
        }
    }
}

struct RootView: View {
    @Environment(Session.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = AppTab.clips

    private enum AppTab { case clips, browse, library, search, you }

    var body: some View {
        @Bindable var session = session
        let api = session.api
        TabView(selection: $tab) {
            Tab("Clips", systemImage: "play.rectangle.on.rectangle", value: .clips) { FeedView(api: api) }
            Tab("Browse", systemImage: "square.grid.2x2", value: .browse) { BrowseView(api: api) }
            Tab("Library", systemImage: "rectangle.stack", value: .library) { LibraryView(api: api) }
            Tab("Search", systemImage: "magnifyingglass", value: .search) { SearchView(api: api) }
            Tab("You", systemImage: "person.crop.circle", value: .you) { YouView() }.badge(session.unread)
        }
        .id(session.generation)
        .overlay(alignment: .bottom) { NoticeView() }
        .animation(.default, value: session.notice)
        .tint(Theme.link)
        .sheet(item: $session.prompt) { SignInView(purpose: $0.purpose) }
        .sheet(isPresented: $session.offersInterests) { InterestsSheet(api: api) }
        .sheet(item: $session.clipToAdd) { AddToPlaylistView(clip: $0, api: api) }
        .sheet(item: $session.link) { AppLinkSheet(link: $0, api: api) }
        .environment(\.openURL, OpenURLAction { open($0) ? .handled : .systemAction })
        .onOpenURL { _ = open($0) }
        .onChange(of: IconAction.shared.url, initial: true) { _, url in
            IconAction.shared.url = nil
            if let url { _ = open(url) }
        }
        // Signing in and coming back to the app both ask again.
        .task(id: session.account?.id) { await session.refreshUnread() }
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await session.refreshUnread() } } }
    }

    /// Whether the app has the page that a link leads to.
    private func open(_ url: URL) -> Bool {
        guard let link = AppLink(url) else { return false }
        switch link {
        case .search: tab = .search
        // Its first screen says why to sign in.
        case .saved where !session.isSignedIn: tab = .library
        default: session.link = link
        }
        return true
    }
}
