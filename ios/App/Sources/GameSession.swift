import UIKit
import UserNotifications

/// What the app does when it leaves the foreground during a lockstep game. iOS
/// suspends a backgrounded app within seconds; a background task stretches that to
/// about 30 s, and nothing stretches it further without an always-on background mode.
/// Detail and measured behaviour: docs/ios.md, App lifecycle.
final class GameSession {
    static let shared = GameSession()

    /// True from Join until the engine exits.
    private(set) var inGame = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var leftAt: Date?
    private var expiredAt: Date?
    /// Told when the player comes back: seconds away, and whether iOS suspended us.
    var onReturn: ((TimeInterval, Bool) -> Void)?
    /// The last return: seconds away, whether iOS had suspended the app, and when. The
    /// game screen uses it to word a lost connection ("You were away too long").
    private(set) var lastReturn: (away: Int, suspended: Bool, at: Date)?

    func gameStarted() {
        inGame = true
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
        UIApplication.shared.isIdleTimerDisabled = false
        endBackgroundTask()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    }

    /// Calls, Control Centre, an app switch: start the background task at once, so the
    /// engine thread keeps sending to the host while the player decides.
    func willResignActive() {
        guard inGame else { return }
        // Stop drawing now, while GPU work is still allowed: iOS ends an app that sends
        // GPU work from the background (on the iPhone 12, signal 9 two seconds after
        // leaving). The sim and the network go on. docs/ios.md, App lifecycle.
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
        guard inGame else { return }
        leftAt = Date()
        expiredAt = nil
        let remaining = UIApplication.shared.backgroundTimeRemaining
        AppLog.write("entered background during game, \(remaining > 1e6 ? "unlimited" : String(format: "%.0f s", remaining)) left")
        warn(after: 1, "Your BAR game is still running",
             "Come back within about 30 seconds, or your game stops and the host can drop you.")
        warn(after: 20, "Last chance to return to BAR", "About 10 seconds left before iOS stops your game.")
    }

    func willEnterForeground() {
        guard inGame else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["away-1", "away-20"])
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        let away = awaySeconds()
        let suspended = expiredAt != nil
        AppLog.write("back in foreground after \(away) s\(suspended ? ", was suspended" : "")")
        lastReturn = (away, suspended, Date())
        leftAt = nil
        onReturn?(TimeInterval(away), suspended)
    }

    func didBecomeActive() {
        if inGame { bar_display_visible(1) }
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
