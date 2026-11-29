import AVFoundation
import UIKit

/// UIKit owns the main thread (UIApplicationMain through @main); the engine runs on a
/// thread of its own (Engine.swift). A bundle whose main never starts UIKit may be
/// killed by the launch watchdog (docs/ios-build.md).
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Ambient: a phone call or another app's audio interrupts us cleanly.
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        AppLog.write("launch, variant \(AppInfo.variant), available memory \(AppInfo.availableMemoryMB()) MB")
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = ContentViewController()
        window.makeKeyAndVisible()
        self.window = window
    }

    // Lifecycle during a game: GameSession.swift.
    func sceneWillResignActive(_ scene: UIScene) { GameSession.shared.willResignActive() }
    func sceneDidEnterBackground(_ scene: UIScene) { GameSession.shared.didEnterBackground() }
    func sceneWillEnterForeground(_ scene: UIScene) { GameSession.shared.willEnterForeground() }
    func sceneDidBecomeActive(_ scene: UIScene) { GameSession.shared.didBecomeActive() }
}

/// Every screen: landscape only, no status bar, home indicator out of the way.
class LandscapeViewController: UIViewController {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .landscape }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    func swap(to next: UIViewController) {
        guard let window = view.window else { return }
        UIView.transition(with: window, duration: 0.2, options: .transitionCrossDissolve) {
            window.rootViewController = next
        }
    }
}
