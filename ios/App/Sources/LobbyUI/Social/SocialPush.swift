import BarLobby
import Foundation
import UserNotifications

/// Invites as notifications, with Join and Decline on the notification itself
/// (docs/lobby-design.md, Invites). The lobby backend will send these through APNs
/// (`bar-push`, docs/ios-app.md, Push notifications) with the payload below; until it
/// exists, SocialModel posts the same thing as a local notification when an invite
/// arrives while the app is in the background or in a game, so the whole path (banner,
/// actions, deep link) runs today.
///
///     {"aps": {"alert": {"title": "BAR", "body": "ollie invited you to Friday 3v3"},
///              "category": "BAR_INVITE", "thread-id": "invites"},
///      "bar": {"type": "lobby-invite", "invite": "i-12", "from": "ollie",
///              "room": "Friday 3v3", "battle": 4, "detail": "Comet Catcher, 5 of 6"}}
///
/// The shell's notification delegate hands the response to `route`, then calls
/// SocialModel.answer(inviteID:accept:) and, on Join, opens the room.
enum SocialPush {
    static let category = "BAR_INVITE"
    static let joinAction = "BAR_JOIN"
    static let declineAction = "BAR_DECLINE"

    /// Registers the invite category and its actions. Called once at launch, before the
    /// first notification can arrive.
    static func registerCategories() {
        // Join opens the app (it has to: the game runs in it); Decline answers in the background.
        let join = UNNotificationAction(identifier: joinAction, title: "Join", options: [.foreground])
        let decline = UNNotificationAction(identifier: declineAction, title: "Decline", options: [.destructive])
        let cat = UNNotificationCategory(identifier: category, actions: [join, decline], intentIdentifiers: [],
                                         options: [])
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            center.setNotificationCategories(existing.filter { $0.identifier != category }.union([cat]))
        }
    }

    /// The payload the backend sends, so local and remote notifications are the same.
    static func payload(_ i: Invite) -> [String: Any] {
        var bar: [String: Any] = ["type": "lobby-invite", "invite": i.id, "from": i.from.name, "room": i.title]
        if case .battle(let b) = i.target { bar["battle"] = b }
        if case .party(let p) = i.target { bar["party"] = p }
        if let d = i.detail { bar["detail"] = d }
        if i.follow { bar["follow"] = true }
        return ["bar": bar]
    }

    static func post(_ i: Invite) {
        let c = UNMutableNotificationContent()
        c.title = "BAR"
        c.body = SocialModel.headline(i) + (i.detail.map { "\n\($0). Tap to join." } ?? ".")
        c.sound = .default
        c.categoryIdentifier = category
        c.threadIdentifier = "invites"
        c.userInfo = payload(i)
        let req = UNNotificationRequest(identifier: "invite-" + i.id, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    /// The invite is gone (answered, the room started or closed): take it off the phone.
    static func withdraw(_ id: String) {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: ["invite-" + id])
        center.removePendingNotificationRequests(withIdentifiers: ["invite-" + id])
    }

    /// What a tapped invite notification asks for: the invite and Join (a tap on the
    /// notification itself counts as Join) or Decline. nil for any other notification.
    struct Answer: Equatable {
        var invite: String
        var accept: Bool
        var battle: BattleID?
    }

    static func route(userInfo: [AnyHashable: Any], action: String) -> Answer? {
        guard let bar = userInfo["bar"] as? [String: Any], bar["type"] as? String == "lobby-invite",
              let id = bar["invite"] as? String, !id.isEmpty, id.count <= 64 else { return nil }
        let accept = action != declineAction && action != UNNotificationDismissActionIdentifier
        return Answer(invite: id, accept: accept, battle: bar["battle"] as? Int)
    }
}
