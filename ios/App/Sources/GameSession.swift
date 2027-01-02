import UIKit
import UserNotifications

/// What the app does when it leaves the foreground during a lockstep game. iOS
/// suspends a backgrounded app within seconds; a background task stretches that to
/// about 30 s, and nothing stretches it further without an always-on background mode.
/// Until then the engine waits without drawing while its network heartbeat keeps the
/// host hearing from us (Recoil net-0004). Detail: docs/architecture.md.
///
/// An offline game (the phone hosts it, docs/content.md) pauses instead: no time
/// limit, no warnings, no report on return. The Away Pause widget (Resources/
/// away_pause.lua) sends BAR's pause when the app writes its signal file.
final class GameSession {
    static let shared = GameSession()

    /// True from Join until the engine exits.
    private(set) var inGame = false
    /// True for an offline game: away pauses it.
    private(set) var offline = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var leftAt: Date?
    private var expiredAt: Date?
    /// Background time iOS gave at didEnterBackground; nil when it read as unlimited.
    private var grantedSeconds: TimeInterval?
    /// Told when the player comes back: seconds away, and whether iOS suspended us.
    var onReturn: ((TimeInterval, Bool) -> Void)?
    /// The last return: seconds away, whether iOS had suspended the app, and when. The
    /// game screen uses it to word a lost connection ("You were away too long").
    private(set) var lastReturn: (away: Int, suspended: Bool, at: Date)?

    func gameStarted(offline: Bool) {
        inGame = true
        self.offline = offline
        PhoneTextures.onMain { $0.pause() }
        AwayPause.signal(false)
        lastReturn = nil
        UIApplication.shared.isIdleTimerDisabled = true
    }

    /// Permission for the "come back" warnings. Asked on the join screen, before a game.
    static func askForNotifications() {
        // Test runs pass -BarAskNotifications NO: the system prompt would cover screenshots.
        // A prompt left unanswered stays on the Simulator's screen across app launches
        // and reinstalls until the Simulator reboots.
        if UserDefaults.standard.object(forKey: "BarAskNotifications") != nil,
           !UserDefaults.standard.bool(forKey: "BarAskNotifications") { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func gameEnded() {
        inGame = false
        AwayPause.signal(false)
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        PhoneTextures.onMain { $0.resume() }
    }

    /// Calls, Control Centre, an app switch: start the background task at once, so the
    /// engine thread keeps sending to the host while the player decides.
    func willResignActive() {
        guard inGame else { return }
        // Offline: say "away" first. The engine's next loop turn runs the widget's
        // Update (which sends the pause) before it waits for the window.
        if offline { AwayPause.signal(true) }
        // Stop drawing now, while GPU work is still allowed: iOS ends an app that sends
        // GPU work from the background (on the iPhone 12, signal 9 two seconds after
        // leaving). The sim and the network go on. docs/building.md.
        bar_display_visible(0)
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "lockstep game") { [weak self] in
            // Out of time: iOS suspends us after this returns. The engine thread stops,
            // the host stops hearing from us and drops us.
            self?.expiredAt = Date()
            AppLog.write("background time ran out, \(self?.awaySeconds() ?? 0) s after leaving; suspending")
            self?.endBackgroundTask()
        }
        AppLog.write("resign active during game, background task \(backgroundTask.rawValue)")
    }

    func didEnterBackground() {
        // No GPU work from here until the app is active again: a thread still in GL
        // (loading, the first frame) waits at its next Vulkan submit.
        bar_display_gpu_allowed(0)
        guard inGame else { return }
        leftAt = Date()
        expiredAt = nil
        let remaining = UIApplication.shared.backgroundTimeRemaining
        grantedSeconds = remaining > 1e6 ? nil : remaining
        AppLog.write("entered background during \(offline ? "offline " : "")game, \(remaining > 1e6 ? "unlimited" : String(format: "%.0f s", remaining)) left")
        guard !offline else { return }
        warn(after: 1, "Your BAR game is still running",
             "Come back within about 30 seconds, or your game stops and the host can drop you.")
        warn(after: 20, "Last chance to return to BAR", "About 10 seconds left before iOS stops your game.")
    }

    func willEnterForeground() {
        guard inGame else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["away-1", "away-20"])
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        let away = awaySeconds()
        // The expiry handler does not always run before iOS suspends the app: away
        // for longer than the background time it gave means suspended as well.
        let suspended = expiredAt != nil || grantedSeconds.map { Double(away) > $0 + 3 } ?? false
        if offline {
            // Paused while away: nothing was lost, nothing to say.
            AppLog.write("back in foreground after \(away) s\(suspended ? ", was suspended" : ""), offline game paused")
            leftAt = nil
            return
        }
        AppLog.write("back in foreground after \(away) s\(suspended ? ", was suspended" : "")")
        lastReturn = (away, suspended, Date())
        leftAt = nil
        onReturn?(TimeInterval(away), suspended)
    }

    func didBecomeActive() {
        bar_display_gpu_allowed(1)
        if inGame {
            // Back: the widget logs it; the game stays paused until the player plays.
            if offline { AwayPause.signal(false) }
            bar_display_visible(1)
        }
        endBackgroundTask()
    }

    private func awaySeconds() -> Int { leftAt.map { Int(Date().timeIntervalSince($0)) } ?? 0 }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    private func warn(after seconds: TimeInterval, _ title: String, _ body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        let r = UNNotificationRequest(identifier: "away-\(Int(seconds))", content: c,
                                      trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false))
        UNUserNotificationCenter.current().add(r)
    }
}

/// The app's side of the Away Pause widget (Resources/away_pause.lua;
/// docs/content.md).
enum AwayPause {
    private static var signalFile: URL { AppPaths.writeDir.appendingPathComponent("LuaUI/bar-app-away") }
    private static var widgetFile: URL {
        AppPaths.writeDir.appendingPathComponent("LuaUI/Widgets/away_pause.lua")
    }

    /// Before an offline game starts: the widget in the write dir, fresh from the bundle.
    static func install() throws {
        guard let bundled = Bundle.main.url(forResource: "away_pause", withExtension: "lua") else {
            AppLog.write("away pause: no widget in the bundle")
            return
        }
        let fm = FileManager.default
        try fm.createDirectory(at: widgetFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: widgetFile)
        try fm.copyItem(at: bundled, to: widgetFile)
    }

    /// Before an online game starts: no widget, so online play is as before.
    static func remove() {
        try? FileManager.default.removeItem(at: widgetFile)
    }

    /// The app is away (true) or back (false). Written before the engine stops drawing,
    /// removed before it draws again.
    static func signal(_ away: Bool) {
        let fm = FileManager.default
        if away {
            if !fm.createFile(atPath: signalFile.path, contents: Data()) {
                AppLog.write("away pause: could not write \(signalFile.lastPathComponent)")
            }
        } else if fm.fileExists(atPath: signalFile.path) {
            try? fm.removeItem(at: signalFile)
        }
    }
}
