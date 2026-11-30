import Foundation

/// Fans events out to every open stream. Safe from any thread.
final class EventHub: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UUID: AsyncStream<LobbyEvent>.Continuation] = [:]

    func stream() -> AsyncStream<LobbyEvent> {
        AsyncStream { c in
            let id = UUID()
            lock.lock(); continuations[id] = c; lock.unlock()
            c.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock(); self.continuations[id] = nil; self.lock.unlock()
            }
        }
    }

    func send(_ e: LobbyEvent) {
        lock.lock(); let cs = Array(continuations.values); lock.unlock()
        for c in cs { c.yield(e) }
    }
}

/// The lobby in memory, for building and testing screens before the backend exists.
/// Three autohosts, a few made-up players, two open battles. With `pace` above zero the
/// players act: one joins your battle, says hello, gets ready, answers a direct message,
/// accepts a friend request or an invite. Starting hands back a GameLaunch for
/// `launchHost` (default the live host on game-host), which plays whatever that host
/// runs, not the battle's settings.
public actor LocalLobby: LobbyService {
    public struct Options: Sendable {
        /// Seconds between the made-up players' actions; 0 turns them off.
        public var pace: Double = 1.5
        public var launchHost = "bar.example.invalid"
        public var launchPort = 8452
        public var game = "BAR Mobile 0.18 (test-32096-66fbac2)"
        public var engine = "recoil_2026.09.03"
        public var map = "Red Comet Remake 1.8 Mobile"
        public init() {}
    }

    /// The colours bar-script deals, in order.
    public static let colours: [TeamColour] = [
        TeamColour(0.10, 0.45, 1.00), TeamColour(1.00, 0.20, 0.15), TeamColour(0.15, 0.85, 0.25),
        TeamColour(1.00, 0.85, 0.10), TeamColour(0.80, 0.30, 1.00), TeamColour(0.10, 0.90, 0.90),
        TeamColour(1.00, 0.55, 0.10), TeamColour(0.95, 0.95, 0.95),
    ]
    /// Two sides, left and right, as bar-script's "lr".
    public static let defaultBoxes: [Int: StartBox] = [
        0: StartBox(left: 0, top: 0, right: 0.25, bottom: 1), 1: StartBox(left: 0.75, top: 0, right: 1, bottom: 1),
    ]

    private let options: Options
    private let hub = EventHub()
    private var myself: User?
    private var users: [UserID: User] = [:]
    private var battlesByID: [BattleID: Battle] = [:]
    private var myBattle: BattleID?
    private var chat: [ChatTarget: [ChatMessage]] = [:]
    private var channels: Set<String> = []
    private var friendList: [UserID: Friend] = [:]
    private var party: Party?
    private var invites: [String: Invite] = [:]
    private var counter = 0

    public init(options: Options = Options()) {
        self.options = options
        for n in ["alex", "sam", "jo", "rui", "kit"] { users["u-\(n)"] = User(id: "u-\(n)", name: n) }
        for n in 1...3 { users["host-\(n)"] = User(id: "host-\(n)", name: "BarHost\(n)", isBot: true) }
        friendList["u-alex"] = Friend(user: users["u-alex"]!, status: .friend)
        friendList["u-sam"] = Friend(user: users["u-sam"]!, status: .friend)
        friendList["u-jo"] = Friend(user: users["u-jo"]!, status: .requestReceived)
        var b1 = Battle(id: 1, title: "sam's 2v2", founder: "host-1", bosses: ["u-sam"], map: options.map,
                        game: options.game, engine: options.engine, maxPlayers: 4, passworded: false, locked: false,
                        inGame: false, users: [], bots: [], modOptions: [:], startBoxes: Self.defaultBoxes)
        b1.users = [BattleUser(user: users["u-sam"]!, status: BattleStatus(ready: true), colour: Self.colours[0])]
        b1.bots = [BattleBot(shortName: "BARb", version: "stable", name: "BARb1", owner: "u-sam",
                             status: BattleStatus(ready: true, team: 1, allyTeam: 1, side: 1),
                             colour: Self.colours[1], options: ["profile": "hard"])]
        var b2 = Battle(id: 2, title: "raptors", founder: "host-2", bosses: ["u-rui"], map: "Quicksilver Remake 1.24 Mobile",
                        game: options.game, engine: options.engine, maxPlayers: 6, passworded: false, locked: false,
                        inGame: false, users: [], bots: [], modOptions: ["raptor_difficulty": "easy"],
                        startBoxes: Self.defaultBoxes)
        b2.users = [BattleUser(user: users["u-rui"]!, status: BattleStatus(), colour: Self.colours[0])]
        b2.bots = [BattleBot(shortName: "RaptorsAI", version: nil, name: "Raptors", owner: "u-rui",
                             status: BattleStatus(ready: true, team: 1, allyTeam: 1, side: 2),
                             colour: Self.colours[6], options: [:])]
        battlesByID = [1: b1, 2: b2]
        users["u-sam"]?.battleID = 1
        users["u-rui"]?.battleID = 2
        users["host-1"]?.battleID = 1
        users["host-2"]?.battleID = 2
    }

    public nonisolated func events() -> AsyncStream<LobbyEvent> { hub.stream() }

    public var me: User? { myself }

    // MARK: Account

    public func signIn(name: String, password: String) async throws -> User {
        guard Self.validName(name) else { throw LobbyError.badName }
        let u = User(id: "me-\(name)", name: name)
        myself = u
        hub.send(.connection(.online))
        hub.send(.battles(summaries()))
        hub.send(.friends(Array(friendList.values)))
        return u
    }

    public func signOut() async {
        if myBattle != nil { try? await leaveBattle() }
        myself = nil
        hub.send(.connection(.signedOut))
    }

    /// The start script's rule for a player name.
    public static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 32
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-[]".contains($0)) }
    }

    // MARK: Battles

    public func battles() async throws -> [BattleSummary] {
        _ = try signedIn()
        return summaries()
    }

    public func hostBattle(title: String, password: String?) async throws -> Battle {
        let me = try signedIn()
        guard let host = users.values.filter({ $0.isBot && $0.battleID == nil }).min(by: { $0.name < $1.name }) else {
            throw LobbyError.refused("No free autohost")
        }
        if myBattle != nil { try await leaveBattle() }
        let id = (battlesByID.keys.max() ?? 0) + 1
        let b = Battle(id: id, title: title, founder: host.id, bosses: [me.id], map: options.map, game: options.game,
                       engine: options.engine, maxPlayers: 8, passworded: !(password ?? "").isEmpty, locked: false,
                       inGame: false, users: [BattleUser(user: me, status: BattleStatus(), colour: Self.colours[0])],
                       bots: [], modOptions: [:], startBoxes: Self.defaultBoxes)
        battlesByID[id] = b
        users[host.id]?.battleID = id
        passwords[id] = password
        myBattle = id
        changed(id)
        later { await $0.arrive("u-alex", in: id) }
        return b
    }
    private var passwords: [BattleID: String?] = [:]

    public func joinBattle(_ id: BattleID, password: String?) async throws -> Battle {
        let me = try signedIn()
        guard var b = battlesByID[id] else { throw LobbyError.noSuchBattle }
        if myBattle == id { return b }
        if b.locked { throw LobbyError.battleLocked }
        if let pw = passwords[id] ?? nil, !pw.isEmpty, pw != password { throw LobbyError.wrongPassword }
        if myBattle != nil { try await leaveBattle() }
        let status = b.playerCount < b.maxPlayers
            ? BattleStatus(team: nextTeam(b), allyTeam: emptiestAllyTeam(b)) : .spectator
        b.users.append(BattleUser(user: me, status: status, colour: freeColour(b)))
        battlesByID[id] = b
        myBattle = id
        system("\(me.name) joined", in: id)
        changed(id)
        return battlesByID[id]!
    }

    public func leaveBattle() async throws {
        let me = try signedIn()
        guard let id = myBattle, var b = battlesByID[id] else { throw LobbyError.notInBattle }
        b.users.removeAll { $0.id == me.id }
        b.bots.removeAll { $0.owner == me.id }
        b.bosses.removeAll { $0 == me.id }
        myBattle = nil
        if b.users.isEmpty {
            battlesByID[id] = nil
            users[b.founder]?.battleID = nil
        } else {
            battlesByID[id] = b
            system("\(me.name) left", in: id)
        }
        hub.send(.leftBattle(reason: "You left the battle"))
        hub.send(.battles(summaries()))
    }

    public func setMyStatus(_ status: BattleStatus, colour: TeamColour?) async throws {
        let me = try signedIn()
        var b = try currentBattle()
        guard let i = b.users.firstIndex(where: { $0.id == me.id }) else { throw LobbyError.notInBattle }
        if status.isPlayer, !b.users[i].status.isPlayer, b.playerCount >= b.maxPlayers { throw LobbyError.battleFull }
        b.users[i].status = status
        if !status.isPlayer { b.users[i].status.ready = false }
        if let colour { b.users[i].colour = colour }
        battlesByID[b.id] = b
        changed(b.id)
    }

    public func addBot(shortName: String, version: String?, options: [String: String],
                       status: BattleStatus) async throws -> BattleBot {
        let me = try signedIn()
        var b = try currentBattle()
        guard b.playerCount < b.maxPlayers else { throw LobbyError.battleFull }
        var n = 1
        let base = shortName.hasSuffix("AI") ? String(shortName.dropLast(2)) : shortName
        while b.bots.contains(where: { $0.name == "\(base)\(n)" }) { n += 1 }
        var s = status
        s.isPlayer = true
        s.ready = true
        let bot = BattleBot(shortName: shortName, version: version, name: "\(base)\(n)", owner: me.id,
                            status: s, colour: freeColour(b), options: options)
        b.bots.append(bot)
        battlesByID[b.id] = b
        changed(b.id)
        return bot
    }

    public func updateBot(_ bot: BattleBot) async throws {
        var b = try currentBattle()
        guard let i = b.bots.firstIndex(where: { $0.name == bot.name }) else { throw LobbyError.noSuchUser }
        try requireOwnerOrBoss(b, owner: b.bots[i].owner)
        b.bots[i] = bot
        battlesByID[b.id] = b
        changed(b.id)
    }

    public func removeBot(name: String) async throws {
        var b = try currentBattle()
        guard let bot = b.bots.first(where: { $0.name == name }) else { throw LobbyError.noSuchUser }
        try requireOwnerOrBoss(b, owner: bot.owner)
        b.bots.removeAll { $0.name == name }
        battlesByID[b.id] = b
        changed(b.id)
    }

    public func setMap(_ map: String) async throws {
        var b = try bossBattle()
        b.map = map
        unready(&b)
        battlesByID[b.id] = b
        system("Map changed to \(map)", in: b.id)
        changed(b.id)
    }

    public func setModOptions(_ opts: [String: String]) async throws {
        var b = try bossBattle()
        b.modOptions.merge(opts) { _, new in new }
        unready(&b)
        battlesByID[b.id] = b
        changed(b.id)
    }

    public func setStartBox(_ box: StartBox?, allyTeam: Int) async throws {
        var b = try bossBattle()
        b.startBoxes[allyTeam] = box
        battlesByID[b.id] = b
        changed(b.id)
    }

    public func force(_ name: String, status: BattleStatus) async throws {
        var b = try bossBattle()
        if let i = b.users.firstIndex(where: { $0.user.name == name }) {
            b.users[i].status = status
        } else if let i = b.bots.firstIndex(where: { $0.name == name }) {
            b.bots[i].status = status
        } else {
            throw LobbyError.noSuchUser
        }
        battlesByID[b.id] = b
        changed(b.id)
    }

    public func kick(_ name: String) async throws {
        var b = try bossBattle()
        guard let u = b.users.first(where: { $0.user.name == name }) else { throw LobbyError.noSuchUser }
        b.users.removeAll { $0.id == u.id }
        battlesByID[b.id] = b
        users[u.id]?.battleID = nil
        system("\(name) was kicked", in: b.id)
        changed(b.id)
    }

    public func start() async throws {
        let me = try signedIn()
        var b = try bossBattle()
        let waiting = b.players.filter { !$0.status.ready && $0.id != me.id }.map(\.user.name)
        guard waiting.isEmpty else { throw LobbyError.notReady(waiting) }
        let unsynced = b.players.filter { $0.status.sync != .synced }.map(\.user.name)
        guard unsynced.isEmpty else { throw LobbyError.unsynced(unsynced) }
        guard b.allyTeams.count >= 2 else { throw LobbyError.refused("A game needs two ally teams") }
        b.inGame = true
        battlesByID[b.id] = b
        users[b.founder]?.inGame = true
        changed(b.id)
        let mine = b.user(me.id)
        hub.send(.gameStarting(GameLaunch(host: options.launchHost, port: options.launchPort, playerName: me.name,
                                          scriptPassword: nil, spectator: mine?.isSpectator ?? true)))
    }

    // MARK: Chat

    public func say(_ text: String, to target: ChatTarget) async throws {
        let me = try signedIn()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        switch target {
        case .battle(let id): guard id == myBattle else { throw LobbyError.notInBattle }
        case .channel(let c): guard channels.contains(c) else { throw LobbyError.refused("Not in #\(c)") }
        case .party(let p): guard party?.id == p else { throw LobbyError.refused("Not in that party") }
        case .direct(let u): guard users[u] != nil else { throw LobbyError.noSuchUser }
        }
        post(ChatMessage(id: nextID("m"), target: target, from: me, text: t, at: Date(), isAction: false, isSystem: false))
        if case .direct(let to) = target, let other = users[to], !other.isBot {
            later { await $0.reply(from: other, text: "on my way") }
        }
    }

    public func history(_ target: ChatTarget) async throws -> [ChatMessage] {
        _ = try signedIn()
        return chat[target] ?? []
    }

    public func joinChannel(_ name: String) async throws {
        _ = try signedIn()
        channels.insert(name)
    }

    public func leaveChannel(_ name: String) async throws {
        _ = try signedIn()
        channels.remove(name)
    }

    // MARK: Friends

    public func friends() async throws -> [Friend] {
        _ = try signedIn()
        return Array(friendList.values).sorted { $0.user.name < $1.user.name }
    }

    public func addFriend(name: String) async throws {
        _ = try signedIn()
        guard let u = users.values.first(where: { $0.name == name && !$0.isBot }) else { throw LobbyError.noSuchUser }
        friendList[u.id] = Friend(user: u, status: .requestSent)
        hub.send(.friends(Array(friendList.values)))
        later { await $0.acceptFriendRequest(from: u.id) }
    }

    public func answerFriend(_ id: UserID, accept: Bool) async throws {
        _ = try signedIn()
        guard let f = friendList[id], f.status == .requestReceived else { throw LobbyError.noSuchUser }
        friendList[id] = accept ? Friend(user: f.user, status: .friend) : nil
        hub.send(.friends(Array(friendList.values)))
    }

    public func removeFriend(_ id: UserID) async throws {
        _ = try signedIn()
        friendList[id] = nil
        hub.send(.friends(Array(friendList.values)))
    }

    // MARK: Parties and invites

    public func createParty() async throws -> Party {
        let me = try signedIn()
        if let party { return party }
        let p = Party(id: nextID("party"), leader: me.id, members: [me], invited: [])
        party = p
        hub.send(.party(p))
        return p
    }

    public func leaveParty() async throws {
        _ = try signedIn()
        party = nil
        hub.send(.party(nil))
    }

    public func invite(_ user: UserID, to target: Invite.Target) async throws {
        _ = try signedIn()
        guard let u = users[user], !u.isBot else { throw LobbyError.noSuchUser }
        switch target {
        case .battle(let id): guard battlesByID[id] != nil else { throw LobbyError.noSuchBattle }
        case .party(let id):
            guard var p = party, p.id == id else { throw LobbyError.noSuchInvite }
            p.invited.append(u)
            party = p
            hub.send(.party(p))
        }
        later { await $0.inviteAccepted(by: u.id, target: target) }
    }

    public func answerInvite(_ id: String, accept: Bool) async throws {
        _ = try signedIn()
        guard let inv = invites.removeValue(forKey: id) else { throw LobbyError.noSuchInvite }
        hub.send(.inviteGone(id: id))
        guard accept else { return }
        switch inv.target {
        case .battle(let b): _ = try await joinBattle(b, password: passwords[b] ?? nil)
        case .party(let pid):
            guard let me = myself else { return }
            party = Party(id: pid, leader: inv.from.id, members: [inv.from, me], invited: [])
            hub.send(.party(party))
        }
    }

    /// Test and preview hook: a made-up player invites you to a battle.
    public func receiveInvite(from name: String, toBattle id: BattleID) {
        guard let u = users.values.first(where: { $0.name == name }), let b = battlesByID[id] else { return }
        let inv = Invite(id: nextID("i"), from: u, target: .battle(id), title: b.title, at: Date())
        invites[inv.id] = inv
        hub.send(.invite(inv))
    }

    // MARK: Made-up players

    private func arrive(_ id: UserID, in battleID: BattleID) {
        guard var b = battlesByID[battleID], let u = users[id], b.user(id) == nil else { return }
        b.users.append(BattleUser(user: u, status: BattleStatus(team: nextTeam(b), allyTeam: emptiestAllyTeam(b), side: 1),
                                  colour: freeColour(b)))
        battlesByID[battleID] = b
        users[id]?.battleID = battleID
        system("\(u.name) joined", in: battleID)
        changed(battleID)
        later { await $0.sayAndReady(id, in: battleID) }
    }

    private func sayAndReady(_ id: UserID, in battleID: BattleID) {
        guard var b = battlesByID[battleID], let i = b.users.firstIndex(where: { $0.id == id }) else { return }
        post(ChatMessage(id: nextID("m"), target: .battle(battleID), from: b.users[i].user, text: "gl hf",
                         at: Date(), isAction: false, isSystem: false))
        b.users[i].status.ready = true
        battlesByID[battleID] = b
        changed(battleID)
    }

    private func reply(from other: User, text: String) {
        post(ChatMessage(id: nextID("m"), target: .direct(other.id), from: other, text: text, at: Date(),
                         isAction: false, isSystem: false))
    }

    private func acceptFriendRequest(from id: UserID) {
        guard let f = friendList[id], f.status == .requestSent else { return }
        friendList[id] = Friend(user: f.user, status: .friend)
        hub.send(.friends(Array(friendList.values)))
    }

    private func inviteAccepted(by id: UserID, target: Invite.Target) {
        switch target {
        case .battle(let b): arrive(id, in: b)
        case .party(let pid):
            guard var p = party, p.id == pid, let who = users[id], !p.members.contains(who) else { return }
            p.invited.removeAll { $0.id == id }
            p.members.append(who)
            party = p
            hub.send(.party(p))
        }
    }

    /// Runs `action` after `pace` seconds; never when pace is 0.
    private nonisolated func later(_ action: @escaping @Sendable (LocalLobby) async -> Void) {
        guard options.pace > 0 else { return }
        let pace = options.pace
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(pace * 1e9))
            guard let self else { return }
            await action(self)
        }
    }

    // MARK: Helpers

    private func signedIn() throws -> User {
        guard let myself else { throw LobbyError.notSignedIn }
        return myself
    }

    private func currentBattle() throws -> Battle {
        _ = try signedIn()
        guard let id = myBattle, let b = battlesByID[id] else { throw LobbyError.notInBattle }
        return b
    }

    private func bossBattle() throws -> Battle {
        let b = try currentBattle()
        guard let me = myself, b.bosses.contains(me.id) else { throw LobbyError.notBoss }
        return b
    }

    private func requireOwnerOrBoss(_ b: Battle, owner: UserID) throws {
        guard let me = myself, owner == me.id || b.bosses.contains(me.id) else { throw LobbyError.notBoss }
    }

    /// A changed map or option clears every player's ready, as BAR's lobby does.
    private func unready(_ b: inout Battle) {
        for i in b.users.indices { b.users[i].status.ready = false }
    }

    private func nextID(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)-\(counter)"
    }

    private func nextTeam(_ b: Battle) -> Int {
        let used = Set(b.players.map(\.status.team) + b.bots.map(\.status.team))
        return (0...).first { !used.contains($0) }!
    }

    private func emptiestAllyTeam(_ b: Battle) -> Int {
        [0, 1].min { a, c in
            b.players.filter { $0.status.allyTeam == a }.count + b.bots.filter { $0.status.allyTeam == a }.count
                < b.players.filter { $0.status.allyTeam == c }.count + b.bots.filter { $0.status.allyTeam == c }.count
        } ?? 0
    }

    private func freeColour(_ b: Battle) -> TeamColour {
        let used = b.users.map(\.colour) + b.bots.map(\.colour)
        return Self.colours.first { !used.contains($0) } ?? Self.colours[0]
    }

    private func summaries() -> [BattleSummary] {
        battlesByID.values.sorted { $0.id < $1.id }.map { b in
            BattleSummary(id: b.id, title: b.title, founderName: users[b.founder]?.name ?? "?", map: b.map, game: b.game,
                          players: b.playerCount, maxPlayers: b.maxPlayers, spectators: b.spectators.count,
                          passworded: b.passworded, locked: b.locked, inGame: b.inGame)
        }
    }

    private func changed(_ id: BattleID) {
        if id == myBattle, let b = battlesByID[id] { hub.send(.battle(b)) }
        hub.send(.battles(summaries()))
    }

    private func post(_ m: ChatMessage) {
        chat[m.target, default: []].append(m)
        hub.send(.chat(m))
    }

    private func system(_ text: String, in battle: BattleID) {
        let founder = battlesByID[battle].flatMap { users[$0.founder] } ?? User(id: "lobby", name: "lobby", isBot: true)
        post(ChatMessage(id: nextID("m"), target: .battle(battle), from: founder, text: text, at: Date(),
                         isAction: false, isSystem: true))
    }
}
