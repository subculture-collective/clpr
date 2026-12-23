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
        .tint(Theme.link)
        .sessionSheets(isOnTop: session.link == nil)
        .sheet(item: $session.link) { AppLinkSheet(link: $0.link, api: api) }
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
        guard !session.isUploading else {
            session.show("Open it again once your video is sent.", isProblem: true)
            return true
        }
        switch link {
        case .search: tab = .search
        // Its first screen says why to sign in.
        case .saved where !session.isSignedIn: tab = .library
        default: session.link = OpenedLink(link: link)
        }
        return true
    }
}

extension View {
    /// The messages and sheets that any screen can ask the session for. A screen shows one sheet
    /// at a time, so a sheet with screens of its own needs these too, and only the one on top shows them.
    func sessionSheets(isOnTop: Bool) -> some View { modifier(SessionSheets(isOnTop: isOnTop)) }
}

private struct SessionSheets: ViewModifier {
    let isOnTop: Bool
    @Environment(Session.self) private var session

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { if isOnTop { NoticeView() } }
            .animation(.default, value: session.notice)
            .sheet(item: Binding { isOnTop ? session.prompt : nil } set: { if isOnTop { session.prompt = $0 } }) {
                SignInView(purpose: $0.purpose)
            }
            .sheet(isPresented: Binding { isOnTop && session.offersInterests } set: { if isOnTop { session.offersInterests = $0 } }) {
                InterestsSheet(api: session.api)
            }
            .sheet(item: Binding { isOnTop ? session.clipToAdd : nil } set: { if isOnTop { session.clipToAdd = $0 } }) {
                AddToPlaylistView(clip: $0, api: session.api)
            }
    }
}
