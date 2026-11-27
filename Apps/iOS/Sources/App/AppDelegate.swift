import SwiftUI
import UIKit

/// The app's one store, shared by every window.
@MainActor
enum AppModel {
    static let store: LightsStore = {
        let store = LightsStore()
        store.start()
        return store
    }()
}

/// The UIKit entry point. The iOS 27 SDK refuses an app without the scene life cycle
/// (measured in probe S-L), so the app has a delegate and a scene delegate, and the
/// Info.plist declares the scene manifest.
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        if LaunchOptions.current.uiTesting { UIView.setAnimationsEnabled(false) }
        // Notifications (W4): the delegate must be in place before launch ends,
        // or a tap that launched the app is lost.
        NotificationRouter.shared.install()
        PushRegistrar.shared.store = AppModel.store
        PushRegistrar.shared.launched()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushRegistrar.shared.didRegister(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushRegistrar.shared.didFailToRegister(error)
    }

    /// The relay's challenge, or a machine's counts for the widgets.
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any])
        async -> UIBackgroundFetchResult {
        await PushRegistrar.shared.didReceiveRemote(userInfo) ? .newData : .noData
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

/// One window: its own navigation over the shared store. On iPad there can be several.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let router = SceneRouter()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let store = AppModel.store
        let url = connectionOptions.urlContexts.first?.url
            ?? NewWindow.url(from: connectionOptions.userActivities)
            ?? LaunchOptions.current.openURL
        let root = RootView(router: router, pendingURL: url).environment(store)
        let window = UIWindow(windowScene: scene)
        let host = RootHostingController(rootView: root)
        host.router = router
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .dark
        window.backgroundColor = UIColor(LightPalette.window)
        window.makeKeyAndVisible()
        self.window = window
    }

    // The foreground, from UIKit itself: an answer on screen is read only while
    // its app is in front (D172).
    func sceneDidBecomeActive(_ scene: UIScene) {
        AppModel.store.scene(ObjectIdentifier(scene), isActive: true)
    }

    // Back in front: the machines look now, and a terminal attaches again (Q7,
    // `NodeTerminalTransport` follows the app's own notifications).
    func sceneWillEnterForeground(_ scene: UIScene) {
        AppModel.store.cameToForeground()
        // A Live Activity iOS ended while the app was away starts again here.
        LiveActivityKeeper.shared.start()
    }

    func sceneWillResignActive(_ scene: UIScene) {
        AppModel.store.scene(ObjectIdentifier(scene), isActive: false)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        AppModel.store.scene(ObjectIdentifier(scene), isActive: false)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        guard let url = URLContexts.first?.url else { return }
        let compact = (scene as? UIWindowScene)?.traitCollection.horizontalSizeClass != .regular
        router.handle(url, store: AppModel.store, compact: compact)
    }
}
