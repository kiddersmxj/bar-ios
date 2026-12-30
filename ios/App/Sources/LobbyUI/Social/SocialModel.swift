import BarLobby
import Foundation
import Observation

/// What the social screens need from the app. The shell builds one; the harness and
/// tests build their own (docs/lobby-design.md, Implementation notes).
struct SocialEnvironment {
    var service: LobbyService
    /// Opens the room screen for the battle the player just joined.
    var openRoom: @MainActor (Battle) -> Void = { _ in }
    /// Switches the shell to the Chat tab on a conversation.
    var openChat: @MainActor (ChatTarget) -> Void = { _ in }
    /// The app is in the background or in a game: invites go out as notifications
    /// instead of the in-app banner (SocialPush).
    var appActive: @MainActor () -> Bool = { true }
}

/// One conversation as the Chat tab lists it.
struct ChatThread: Identifiable, Hashable {
    var target: ChatTarget
    var title: String
    var messages: [ChatMessage] = []
    var unread = 0
    var id: ChatTarget { target }
}

/// Friends, people on the server, the party, invites and chat, kept current from the
/// lobby's events. One per app; Home, Room and the tab bar read it too (badges, party).
@MainActor @Observable
final class SocialModel {
    let env: SocialEnvironment

    private(set) var me: User?
    private(set) var friends: [Friend] = []
    private(set) var people: [User] = []
    private(set) var party: Party?
    /// The battle the player is in, as the lobby last sent it.
    private(set) var battle: Battle?
    /// Invites waiting for an answer, newest last. The banner shows the newest.
    private(set) var invites: [Invite] = []
    /// Room first, then party, then channels and direct conversations by last message.
    private(set) var threads: [ChatThread] = []
    /// The conversation on screen: its messages count as read as they arrive.
    var reading: ChatTarget?
    /// A line for the banner when something failed.
    var error: String?

    /// One-tap messages above the text field (docs/lobby-design.md, Chat).
    static let presets = ["gl hf", "Ready?", "One more", "brb", "gg", "wp"]

    private var listener: Task<Void, Never>?

    init(env: SocialEnvironment) {
        self.env = env
    }

    // MARK: Derived

    var requests: [Friend] { friends.filter { $0.status == .requestReceived }.sorted { $0.user.name < $1.user.name } }
    var sent: [Friend] { friends.filter { $0.status == .requestSent }.sorted { $0.user.name < $1.user.name } }
    /// Online friends as far as the lobby really knows (`User.seen`): on BAR a friend
    /// outside our room is just online.
    var online: [Friend] {
        friends.filter { $0.status == .friend && $0.user.online }
            .map { f in var f = f; f.user = seen(f.user); return f }
            .sorted { Self.order($0.user) < Self.order($1.user) }
    }

    private var knowsWhereUsersAre: Bool { env.service.knowsWhereUsersAre }
    func seen(_ u: User) -> User { u.seen(knowsWhereUsersAre: knowsWhereUsersAre, myRoom: battle?.id) }
    var offline: [Friend] {
        friends.filter { $0.status == .friend && !$0.user.online }
            .sorted { ($0.user.since ?? .distantPast) > ($1.user.since ?? .distantPast) }
    }
    /// Everyone on the server who is not a friend and not asked yet: "add by name".
    var strangers: [User] {
        let known = Set(friends.map(\.id))
        return people.filter { !known.contains($0.id) && $0.id != me?.id }
    }
    /// Friends tab badge: requests and invites waiting.
    var friendsBadge: Int { requests.count + invites.count }
    /// Chat tab badge.
    var chatBadge: Int { threads.reduce(0) { $0 + $1.unread } }
    var inParty: Bool { party != nil }
    var leadsParty: Bool { party != nil && party?.leader == me?.id }

    /// Playing first, then in a room, in the lobby, away; by name inside each.
    private static func order(_ u: User) -> String {
        let rank: Int
        switch u.presence {
        case .inRoom: rank = 0
        case .playing: rank = 1
        case .lobby: rank = 2
        case .away: rank = 3
        case .offline: rank = 4
        }
        return "\(rank)\(u.name)"
    }

    // MARK: Events

    /// Starts listening; called once by the shell before sign-in, so nothing is missed.
    func start() {
        guard listener == nil else { return }
        let stream = env.service.events()
        listener = Task { [weak self] in
            for await e in stream {
                guard let self else { return }
                await self.handle(e)
            }
        }
    }

    func stop() { listener?.cancel(); listener = nil }

    /// Reads the state that existed before the stream opened.
    func refresh() async {
        me = await env.service.me
        do {
            friends = try await env.service.friends()
            people = try await env.service.people()
        } catch {
            self.error = "\(error)"
        }
    }

    private func handle(_ e: LobbyEvent) async {
        switch e {
        case .connection(.online):
            await refresh()
        case .connection(.signedOut):
            friends = []; people = []; party = nil; battle = nil; invites = []; threads = []
        case .connection: break
        case .friends(let f): friends = f
        case .people(let p): people = p
        case .party(let p):
            let wasIn = party?.id
            party = p
            if let p { ensureThread(.party(p.id)) }
            if let old = wasIn, old != p?.id { threads.removeAll { $0.target == .party(old) } }
        case .battle(let b):
            if battle?.id != b.id { threads.removeAll { if case .battle = $0.target { return true }; return false } }
            battle = b
            ensureThread(.battle(b.id))
        case .leftBattle:
            if let b = battle { threads.removeAll { $0.target == .battle(b.id) } }
            battle = nil
        case .chat(let m): add(m)
        case .invite(let i):
            invites.removeAll { $0.id == i.id }
            invites.append(i)
            if !env.appActive() { SocialPush.post(i) }
        case .inviteGone(let id):
            invites.removeAll { $0.id == id }
            SocialPush.withdraw(id)
        case .battles, .gameStarting, .signedInElsewhere, .loginQueued, .emailCodeNeeded, .voteStarted: break
        }
    }

    // MARK: Chat

    private func add(_ m: ChatMessage) {
        let i = ensureThread(m.target)
        // The history fetch for a new thread can bring this line first.
        guard !threads[i].messages.contains(where: { $0.id == m.id }) else { return }
        threads[i].messages.append(m)
        if m.from.id != me?.id, !m.isSystem, reading != m.target { threads[i].unread += 1 }
        sortThreads()
    }

    @discardableResult
    private func ensureThread(_ t: ChatTarget) -> Int {
        if let i = threads.firstIndex(where: { $0.target == t }) { return i }
        threads.append(ChatThread(target: t, title: title(t)))
        sortThreads()
        let i = threads.firstIndex { $0.target == t }!
        // Lines from before this thread was open (the room's last few, a party's start).
        Task { [weak self] in
            guard let self, let old = try? await self.env.service.history(t) else { return }
            self.mergeHistory(old, into: t)
        }
        return i
    }

    private func mergeHistory(_ old: [ChatMessage], into t: ChatTarget) {
        guard let i = threads.firstIndex(where: { $0.target == t }) else { return }
        let have = Set(threads[i].messages.map(\.id))
        let missing = old.filter { !have.contains($0.id) }
        guard !missing.isEmpty else { return }
        threads[i].messages = (missing + threads[i].messages).sorted { $0.at < $1.at }
    }

    private func sortThreads() {
        func key(_ t: ChatThread) -> (Int, Date) {
            switch t.target {
            case .battle: return (0, .distantFuture)
            case .party: return (1, .distantFuture)
            case .channel, .direct: return (2, t.messages.last?.at ?? .distantPast)
            }
        }
        threads.sort { a, b in
            let ka = key(a), kb = key(b)
            return ka.0 != kb.0 ? ka.0 < kb.0 : ka.1 > kb.1
        }
    }

    func title(_ t: ChatTarget) -> String {
        switch t {
        case .battle: return "Room"
        case .party: return "Party"
        case .channel(let c): return "#" + c
        case .direct(let id): return name(id)
        }
    }

    func name(_ id: UserID) -> String {
        people.first { $0.id == id }?.name ?? friends.first { $0.id == id }?.user.name ?? id
    }

    func thread(_ t: ChatTarget) -> ChatThread? { threads.first { $0.target == t } }

    func markRead(_ t: ChatTarget) {
        guard let i = threads.firstIndex(where: { $0.target == t }) else { return }
        threads[i].unread = 0
    }

    /// Opens (or creates) a direct conversation.
    func openDirect(_ id: UserID) -> ChatTarget {
        let t = ChatTarget.direct(id)
        ensureThread(t)
        return t
    }

    func say(_ text: String, to t: ChatTarget) async {
        await run { try await self.env.service.say(text, to: t) }
    }

    // MARK: Friends

    func addFriend(_ u: User) async { await run { try await self.env.service.addFriend(name: u.name) } }
    func answerFriend(_ id: UserID, accept: Bool) async {
        await run { try await self.env.service.answerFriend(id, accept: accept) }
    }
    func removeFriend(_ id: UserID) async { await run { try await self.env.service.removeFriend(id) } }

    /// What a friend's row and sheet offer: by presence, and only what the lobby supports
    /// (`FriendAction.offer`; docs/lobby-design.md, Friends; docs/lobby-ui.md).
    func action(for u: User) -> FriendAction {
        let s = env.service
        return .offer(for: u, myRoom: battle?.id, party: party, knowsWhereUsersAre: s.knowsWhereUsersAre,
                      hasRoomInvites: s.hasRoomInvites, hasParties: s.hasParties)
    }

    func join(_ id: BattleID) async {
        await run {
            let b = try await self.env.service.joinBattle(id, password: nil)
            self.env.openRoom(b)
        }
    }

    /// To the room when in one, otherwise to the party (made first if needed).
    func invite(_ u: User) async {
        await run {
            if let b = self.battle {
                try await self.env.service.invite(u.id, to: .battle(b.id))
            } else {
                let p: Party
                if let party = self.party { p = party } else { p = try await self.env.service.createParty() }
                try await self.env.service.invite(u.id, to: .party(p.id))
            }
        }
    }

    // MARK: Party and invites

    func createParty() async { await run { _ = try await self.env.service.createParty() } }
    func leaveParty() async { await run { try await self.env.service.leaveParty() } }

    func answer(_ inv: Invite, accept: Bool) async {
        invites.removeAll { $0.id == inv.id }
        SocialPush.withdraw(inv.id)
        await run {
            try await self.env.service.answerInvite(inv.id, accept: accept)
            if accept, case .battle = inv.target, let b = self.battle { self.env.openRoom(b) }
        }
    }

    /// From a tapped notification's Join or Decline (SocialPush).
    func answer(inviteID: String, accept: Bool) async {
        if let inv = invites.first(where: { $0.id == inviteID }) {
            await answer(inv, accept: accept)
        } else if accept {
            error = LobbyError.noSuchInvite.description
        }
    }

    /// The banner's text: "ollie invited you to Friday 3v3", "Follow ollie into ...".
    nonisolated static func headline(_ i: Invite) -> String {
        if i.follow { return "Follow \(i.from.name) into \(i.title)" }
        switch i.target {
        case .battle: return "\(i.from.name) invited you to \(i.title)"
        case .party: return "\(i.from.name) invited you to a party"
        }
    }

    // MARK: Presence lines

    /// The second line of a friend row: "In room Friday 3v3", "Playing on Avalanche, 14 min".
    func presenceLine(_ u: User, now: Date = Date()) -> String {
        if u.whereUnknown(knowsWhereUsersAre: knowsWhereUsersAre, myRoom: battle?.id) { return "Online" }
        switch u.presence {
        case .offline: return Self.ago(u.since, now: now)
        case .lobby: return "In the lobby"
        case .away: return u.since.map { "Away for \(Self.minutes(since: $0, now: now))" } ?? "Away"
        case .inRoom(let id): return "In room " + (roomTitle(id) ?? "")
        case .playing(let id):
            let map = id.flatMap(roomMap).map { " on \($0)" } ?? ""
            let t = u.since.map { ", \(Self.minutes(since: $0, now: now))" } ?? ""
            return "Playing\(map)\(t)"
        }
    }

    /// Room titles and maps for presence lines, from the rooms list.
    var roomTitles: [BattleID: (title: String, map: String)] = [:]
    private func roomTitle(_ id: BattleID) -> String? { roomTitles[id]?.title ?? (battle?.id == id ? battle?.title : nil) }
    private func roomMap(_ id: BattleID) -> String? { roomTitles[id].map { Self.shortMap($0.map) } }

    func noteRooms(_ list: [BattleSummary]) {
        roomTitles = Dictionary(uniqueKeysWithValues: list.map { ($0.id, ($0.title, $0.map)) })
    }

    static func shortMap(_ map: String) -> String {
        var words = map.split(separator: " ")
        if words.last == "Mobile" { words.removeLast() }
        if let v = words.last, v.first?.isNumber == true { words.removeLast() }
        return words.joined(separator: " ")
    }

    static func minutes(since d: Date, now: Date) -> String {
        let m = max(1, Int(now.timeIntervalSince(d) / 60))
        return m < 60 ? "\(m) min" : "\(m / 60) h"
    }

    static func ago(_ d: Date?, now: Date) -> String {
        guard let d else { return "Offline" }
        let s = now.timeIntervalSince(d)
        switch s {
        case ..<3600: return "\(max(1, Int(s / 60))) min ago"
        case ..<86400: return "\(Int(s / 3600)) h ago"
        case ..<(2 * 86400): return "Yesterday"
        case ..<(7 * 86400): return "\(Int(s / 86400)) days ago"
        case ..<(14 * 86400): return "1 week ago"
        default: return "\(Int(s / (7 * 86400))) weeks ago"
        }
    }

    /// "rowan@github, iphone-12" or "dani@github, PC".
    static func identity(_ u: User) -> String {
        let device = u.isPC ? "PC" : (u.device ?? "")
        return [u.login, device.isEmpty ? nil : device].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Helpers

    private func run(_ body: @escaping @MainActor () async throws -> Void) async {
        do { try await body() } catch { self.error = (error as? LobbyError)?.description ?? "\(error)" }
    }
}
