import SwiftUI

@main
struct CLPRApp: App {
    private let api = APIClient.live()

    init() {
        Theme.applyNavigationBar()
    }

    var body: some Scene {
        WindowGroup {
            FeedView(api: api)
                .tint(Theme.link)
        }
    }
}
