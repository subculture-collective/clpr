import UIKit

/// What was picked from the menu of the app's icon, until RootView opens it.
/// Each action's type in project.yml is the address of the page it leads to.
@MainActor @Observable final class IconAction {
    static let shared = IconAction()
    var url: URL?

    func take(_ item: UIApplicationShortcutItem?) {
        url = item.flatMap { URL(string: $0.type) }
    }
}

/// SwiftUI has no way of its own to hear about the menu.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        IconAction.shared.take(options.shortcutItem)
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor item: UIApplicationShortcutItem) async -> Bool {
        IconAction.shared.take(item)
        return true
    }
}
