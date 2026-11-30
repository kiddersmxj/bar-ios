import AVFoundation
import UIKit

/// UIKit owns the main thread (UIApplicationMain through @main); the engine runs on a
/// thread of its own (Engine.swift). A bundle whose main never starts UIKit may be
/// killed by the launch watchdog (docs/ios-build.md).
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Ambient: game sound mixes with the player's own music and obeys the silent
        // switch, and a phone call interrupts us cleanly. Active before the engine opens
        // its OpenAL device (CoreAudio), and again when an interruption ends.
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.ambient)
            try audio.setActive(true)
        } catch { AppLog.write("audio session: \(error)") }
        SimAudio.apply()
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                               object: audio, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
            do { try audio.setActive(true) } catch { AppLog.write("audio session: \(error)") }
        }
        AppLog.write("build \(AppInfo.buildStamp), executable \(AppInfo.executableUUID())")
        AppLog.write("launch, available memory \(AppInfo.availableMemoryMB()) MB")
        Push.shared.start()
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Push.shared.registered(deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Push.shared.failed(error)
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
        window.rootViewController = LobbyRootViewController()
        window.makeKeyAndVisible()
        self.window = window
        openLinks(connectionOptions.urlContexts)
    }

    // bar:// links (docs/lobby-ui.md, Deep links). They wait for the launch steps.
    func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) { openLinks(contexts) }

    private func openLinks(_ contexts: Set<UIOpenURLContext>) {
        for c in contexts {
            if let link = DeepLink(url: c.url) { LobbyApp.shared.handle(link) }
        }
    }

    // Lifecycle during a game: GameSession.swift.
    func sceneWillResignActive(_ scene: UIScene) { GameSession.shared.willResignActive() }
    func sceneDidEnterBackground(_ scene: UIScene) { GameSession.shared.didEnterBackground() }
    func sceneWillEnterForeground(_ scene: UIScene) { GameSession.shared.willEnterForeground() }
    func sceneDidBecomeActive(_ scene: UIScene) { GameSession.shared.didBecomeActive() }
}

/// Every screen's base. The app is portrait outside a game and landscape (either side)
/// while the engine runs: a screen says which with `orientations`, and `swap` asks the
/// scene to turn when the next screen wants a different one (docs/ios-app.md, Orientation).
class ShellViewController: UIViewController {
    /// Lobby screens are portrait; GameViewController overrides this with `.landscape`.
    var orientations: UIInterfaceOrientationMask { .portrait }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { orientations }
    override var prefersStatusBarHidden: Bool { orientations != .portrait }
    /// The lobby is dark (BAR's art): white status bar text.
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { orientations != .portrait }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge {
        orientations == .portrait ? [] : .all
    }

    func swap(to next: ShellViewController) {
        guard let window = view.window else { return }
        UIView.transition(with: window, duration: 0.2, options: .transitionCrossDissolve) {
            window.rootViewController = next
        }
        Orientation.request(next.orientations, for: next)
    }
}

enum Orientation {
    /// Turns the scene to `mask` if it is not already in it. iOS 16+ API: the root view
    /// controller must already allow the new orientations, hence the
    /// setNeedsUpdateOfSupportedInterfaceOrientations call first.
    static func request(_ mask: UIInterfaceOrientationMask, for root: UIViewController) {
        root.setNeedsUpdateOfSupportedInterfaceOrientations()
        guard let scene = root.view.window?.windowScene ?? activeScene else { return }
        if mask.contains(scene.interfaceOrientation.mask) { return }
        AppLog.write("orientation: \(scene.interfaceOrientation.name) to \(mask == .portrait ? "portrait" : "landscape")")
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { error in
            AppLog.write("orientation: request refused: \(error)")
        }
    }

    static var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }
}

extension UIInterfaceOrientation {
    var mask: UIInterfaceOrientationMask {
        switch self {
        case .portrait: return .portrait
        case .portraitUpsideDown: return .portraitUpsideDown
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        default: return []
        }
    }
    var name: String {
        switch self {
        case .portrait: return "portrait"
        case .portraitUpsideDown: return "portrait upside down"
        case .landscapeLeft: return "landscape left"
        case .landscapeRight: return "landscape right"
        default: return "unknown"
        }
    }
}
