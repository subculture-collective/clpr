import SwiftUI

@main
struct CLPRApp: App {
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

    var body: some View {
        @Bindable var session = session
        let api = session.api
        TabView {
            Tab("Clips", systemImage: "play.rectangle.on.rectangle") { FeedView(api: api) }
            Tab("Browse", systemImage: "square.grid.2x2") { BrowseView(api: api) }
            Tab("Library", systemImage: "rectangle.stack") { LibraryView(api: api) }
            Tab("Search", systemImage: "magnifyingglass") { SearchView(api: api) }
            Tab("You", systemImage: "person.crop.circle") { YouView() }
        }
        .id(session.generation)
        .overlay(alignment: .bottom) { NoticeView() }
        .animation(.default, value: session.notice)
        .tint(Theme.link)
        .sheet(item: $session.prompt) { SignInView(purpose: $0.purpose) }
        .sheet(item: $session.clipToAdd) { AddToPlaylistView(clip: $0, api: api) }
    }
}
