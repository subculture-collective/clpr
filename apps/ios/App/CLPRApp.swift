import SwiftUI

@main
struct CLPRApp: App {
    private let api = APIClient.live()

    init() {
        Theme.applyNavigationBar()
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Hot", systemImage: "flame") { FeedView(api: api) }
                Tab("Browse", systemImage: "square.grid.2x2") { BrowseView(api: api) }
                Tab("Search", systemImage: "magnifyingglass") { SearchView(api: api) }
            }
                .tint(Theme.link)
        }
    }
}
