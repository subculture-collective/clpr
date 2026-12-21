import SwiftUI

@main
struct CLPRApp: App {
    private let api = APIClient.live()

    init() {
        Theme.applyNavigationBar()
    }

    var body: some Scene {
        WindowGroup {
            FeedView(fetch: { page in try await api.clips(page: page) })
                .tint(Theme.link)
        }
    }
}
