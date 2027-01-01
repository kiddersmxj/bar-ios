import UIKit
import UserNotifications

/// A game invite from a push (docs/ios-app.md, Push notifications). Kept in
/// UserDefaults for ten minutes, so an invite that arrives during a game still fills
/// the join screen after it, or on the next launch.
struct PushInvite: Codable {
    let from: String
    let room: String
    let host: String
    let port: Int
    let received: Date

    static let lifetime: TimeInterval = 600
    private static let key = "BarPendingInvite"

    init?(userInfo: [AnyHashable: Any]) {
        guard let bar = userInfo["bar"] as? [String: Any], bar["type"] as? String == "invite",
              let from = bar["from"] as? String, let room = bar["room"] as? String else { return nil }
        let host = (bar["host"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? Settings.defaultHost
        let port = (bar["port"] as? Int).flatMap { (1...65535).contains($0) ? $0 : nil } ?? Settings.defaultPort
        guard host.allSatisfy({ $0.isLetter || $0.isNumber || ".-:".contains($0) }) else { return nil }
        self.from = String(from.prefix(32))
        self.room = String(room.prefix(64))
        self.host = host
        self.port = port
        received = Date()
    }

    /// The invite waiting for the join screen, if it is still fresh.
    static var pending: PushInvite? {
        get {
            guard let data = UserDefaults.standard.data(forKey: key),
                  let i = try? JSONDecoder().decode(PushInvite.self, from: data),
                  Date().timeIntervalSince(i.received) < lifetime else { return nil }
            return i
        }
        set {
            if let v = newValue, let data = try? JSONEncoder().encode(v) {
                UserDefaults.standard.set(data, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}

/// Remote notifications: registers with APNs at every launch, hands the device token
/// to the lobby, and turns a tapped invite into a filled join screen.
final class Push: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Push()
    /// Posted on the main queue when a tapped invite is waiting in `PushInvite.pending`.
    static let inviteArrived = Notification.Name("BarInviteArrived")

    private(set) var token: String?

    /// From `didFinishLaunching`, so a tap that launched the app reaches the delegate.
    func start() {
        UNUserNotificationCenter.current().delegate = self
        // Join and Decline on lobby invites (SocialPush), before any can arrive.
        SocialPush.registerCategories()
        // No push server in this build: no APNs registration (and no entitlement for it).
        guard Settings.pushEnabled else {
            AppLog.write("push: off, no push server in this build")
            return
        }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func registered(_ deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        token = hex
        let env = Push.environment
        AppLog.write("push: registered, \(env), token ...\(hex.suffix(6))")
        // The whole token goes in a file of its own for test runs to pull, not in app.log.
        try? "\(hex) \(env)\n".write(to: AppPaths.writeDir.appendingPathComponent("push-token.txt"),
                                     atomically: true, encoding: .utf8)
        sendToLobby()
    }

    func failed(_ error: Error) {
        AppLog.write("push: registration failed: \(error.localizedDescription)")
    }

    /// POST the token to the lobby, when one is set. Again after Join, so the lobby
    /// learns the player name that goes with this phone. Interface: docs/ios-app.md.
    func sendToLobby() {
        guard let token, let base = Settings.lobbyURL else { return }
        #if targetEnvironment(simulator)
        // A Simulator signs in as its Mac's owner: its token would get their invites.
        // `-BarPushTest YES` sends it anyway (push tests).
        guard UserDefaults.standard.bool(forKey: "BarPushTest") else {
            AppLog.write("push: Simulator, token not sent to the lobby")
            return
        }
        #endif
        var req = URLRequest(url: base.appendingPathComponent("v1/push-token"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 15
        let body: [String: Any] = [
            "device": UIDevice.current.identifierForVendor?.uuidString ?? "",
            "player": Settings.playerName,
            "token": token,
            "environment": Push.environment,
            "bundle": Bundle.main.bundleIdentifier ?? "",
            "build": AppInfo.buildStamp,
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req) { _, resp, err in
            let status = (resp as? HTTPURLResponse)?.statusCode
            AppLog.write("push: lobby \(status.map(String.init) ?? "no answer")\(err.map { " (\($0.localizedDescription))" } ?? "")")
        }.resume()
    }

    /// The APNs environment the token belongs to: the profile's `aps-environment`
    /// (development profile: development, ad hoc: production). Simulator builds carry no
    /// profile and get sandbox tokens.
    static let environment: String = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"), let end = text.range(of: "</plist>"),
              let plist = try? PropertyListSerialization.propertyList(
                  from: Data(text[start.lowerBound..<end.upperBound].utf8), format: nil) as? [String: Any],
              let ent = plist["Entitlements"] as? [String: Any],
              let env = ent["aps-environment"] as? String else { return "development" }
        return env
    }()

    // In the foreground: show the banner, except over a game.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completion: @escaping (UNNotificationPresentationOptions) -> Void) {
        completion(GameSession.shared.inGame ? [] : [.banner, .sound])
    }

    // A tap on a notification. Invites go to the join screen; the "come back" warnings
    // need nothing, the tap alone brings the game back.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completion: @escaping () -> Void) {
        defer { completion() }
        let info = response.notification.request.content.userInfo
        // Lobby invites (SocialPush payload): Join or Decline, then the room. They wait for
        // the launch steps when the tap started the app.
        if let a = SocialPush.route(userInfo: info, action: response.actionIdentifier) {
            let link = DeepLink.invite(id: a.invite, accept: a.accept, room: a.battle)
            AppLog.write("push: lobby invite, \(link)")
            Task { @MainActor in LobbyApp.shared.handle(link) }
            return
        }
        guard let invite = PushInvite(userInfo: info) else { return }
        // bar-room's !invite sends this older payload with the room's battle id. In the
        // lobby that opens the room; only direct join test runs use the join screen.
        if !Settings.autoJoin, let battle = Int(invite.room) {
            AppLog.write("push: invite tapped, room \(battle)")
            Task { @MainActor in LobbyApp.shared.handle(.room(battle)) }
            return
        }
        // Old host and port invites fill the hidden direct join screen.
        AppLog.write("push: invite tapped, room \(invite.room)")
        PushInvite.pending = invite
        NotificationCenter.default.post(name: Push.inviteArrived, object: nil)
    }
}
