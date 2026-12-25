import Observation
import UIKit

/// Home Screen quick actions "Zip" and "Unzip" (declared in project.yml).
@Observable @MainActor
final class QuickActions {
    static let shared = QuickActions()

    var pending: AppMode?

    @discardableResult
    func receive(_ item: UIApplicationShortcutItem) -> Bool {
        switch item.type {
        case "com.sevenlabs.zipit.zip": pending = .zip
        case "com.sevenlabs.zipit.unzip": pending = .unzip
        default: return false
        }
        return true
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    // Cold launch.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem {
            QuickActions.shared.receive(item)
        }
    }

    // Already running.
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        completionHandler(QuickActions.shared.receive(shortcutItem))
    }
}
