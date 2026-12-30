import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// The Spring lobby protocol, as BAR's Chobby speaks it, against our lobby (uberserver
/// plus the bar-room bot, docs/lobby-protocol.md). Who you are comes from Tailscale: the
/// name you sign in with is bound to your Tailscale login, and the password is ignored.
///
/// Room changes (map, options, start boxes, boss, kick, start, invites) are chat commands
/// to the room's founder, sent privately so the room's chat stays clean; the room answers
/// privately with a refusal or publicly with what changed.
///
/// Keeps itself connected: PING every 20 s, and when the line drops it signs in again
/// (backing off to 30 s) and rejoins the channels and the battle it was in.
///
/// With `Options.server` set to `.bar` it speaks to BAR's own Teiserver instead, with a
/// real BAR account (docs/lobby-client.md, BAR server mode).
public actor SpringLobby: LobbyService {
    /// Which lobby the line goes to. `.own` is our uberserver and bar-room; `.bar` is
    /// BAR's Teiserver with its SPADS rooms.
    public enum Server: Sendable { case own, bar }

    /// The client name sent to BAR's lobby, shown to others. Honest, not another lobby's
    /// name. Letters and spaces only: Teiserver keeps just the leading `[a-zA-Z ]+`.
    public static let barClientName = "BAR Mobile"
    /// Commands a minute this client sends BAR at most; Teiserver cuts the line at 200.
    static let barCommandCap = 150
    /// Seconds at least between commands to a SPADS room: SPADS ignores a player for a
    /// minute after 20 in 5 s (spads_cluster.conf cmdFloodAutoIgnore).
    static let spadsSpacing = 0.3

    public struct Options: Sendable {
        public var server = Server.own
        public var host = "lobby.example.invalid"
        public var port = 8200
        /// Shown to others (ADDUSER).
        public var agent = "BAR-iOS 1.0"
        /// Seconds between PINGs; the lobby drops a client silent for 60 s.
        public var keepalive: Double = 20
        /// Seconds to wait for an answer before a call fails.
        public var timeout: Double = 15
        public var reconnect = true
        /// Whether this phone has the battle's game and map, for the sync bit. The app
        /// downloads what the host plays, so the default says yes.
        public var hasContent: @Sendable (_ map: String, _ game: String) -> Bool = { _, _ in true }
        /// The channel where room bots say their room list line (bar-room's ROOMS_CHANNEL).
        public var roomsChannel = "bar_rooms"
        /// BAR only: the client name in LOGIN.
        public var clientName = SpringLobby.barClientName
        /// BAR only: this install's user ID, `<uint32> <16 lowercase hex>`, made once with
        /// `SpringLobby.newUserID()` and kept by the app. BAR links accounts that share one.
        public var userID = ""
        /// BAR only: seconds at least between automatic sign-ins after a drop.
        public var reconnectSpacing: Double = 20
        /// BAR only: seconds between heartbeats while the sign-in is queued.
        public var queueHeartbeat: Double = 20
        /// BAR only: the engine version this phone runs; rooms on another are hidden.
        public var engineVersion = PhoneEngine.version
        public init() {}

        /// BAR's official lobby, server4, plain TCP 8200.
        public static func bar(userID: String) -> Options {
            var o = Options()
            o.server = .bar
            o.host = "server4.beyondallreason.info"
            o.port = 8200
            o.userID = userID
            return o
        }
    }

    private struct Room {
        var battle: Battle
        var ip: String
        var port: Int
        var spectatorCount = 0
        /// The room bot's own list line, for rooms we are not in.
        var info: RoomInfo?
    }

    /// BAR: a room's team layout, from `s.battle.teams` or SPADS's BarManager line.
    private struct Teams { var size: Int?; var count: Int? }

    /// bar-room's "ROOM {json}" line in the rooms channel (docs/lobby-protocol.md, Room list).
    struct RoomInfo: Decodable, Equatable {
        var id: Int
        var boss: [String]
        var ranked: Bool
        var maxunits: Int?
        var pve: String?
        var bots: Int
        var players: Int
        var specs: Int
        var started: Double?
        var password: Bool?
        var vote: Vote?

        struct Vote: Decodable, Equatable {
            var cmd: String
            var by: String
            var yes: [String]
            var no: [String]
            var need: Int
            var ends: Double
        }
    }

    fileprivate enum Match { case ok, fail(LobbyError) }
    /// One wait for an answer; used on the actor only.
    private final class Pending {
        let id = UUID()
        let match: (String) -> Match?
        var result: Result<String, Error>?
        var continuation: CheckedContinuation<String, Error>?
        var timeout = 15.0
        var silenceIsOK = false
        /// Waits on past its timeout (BAR's login queue).
        var hold = false
        init(match: @escaping (String) -> Match?) { self.match = match }
        func finish(_ r: Result<String, Error>) {
            guard result == nil else { return }
            result = r
            continuation?.resume(with: r)
            continuation = nil
        }
    }

    private let options: Options
    private let hub = EventHub()
    private var connection: LineConnection?
    private var reader: Task<Void, Never>?
    private var pinger: Task<Void, Never>?
    private var lastHeard = Date()

    private var wantName: String?
    private var password = ""
    private var myself: User?
    private var loginDone = false
    private var reconnecting = false

    private var users: [String: User] = [:]
    private var rawStatus: [String: Int] = [:]
    private var rooms: [BattleID: Room] = [:]
    private var myBattle: BattleID?
    private var scriptPassword = ""
    private var myStatus = BattleStatus()
    private var myColour = TeamColour(0.10, 0.45, 1.00)
    private var botProfiles: [String: String] = [:]
    private var chat: [ChatTarget: [ChatMessage]] = [:]
    private var channels: Set<String> = []
    private var friendList: [String: Friend] = [:]
    private var friendsPending: [String: Friend] = [:]
    private var invites: [String: Invite] = [:]
    private var waiters: [UUID: Pending] = [:]
    private var joining = false
    private var counter = 0

    // BAR only.
    private var loginWait: Pending?
    private var queued = false
    private var queueBeat: Task<Void, Never>?
    private var agreementLines: [String] = []
    /// Signed in, waiting for the email code on this line (CONFIRMAGREEMENT).
    private var awaitingCode = false
    /// The server's last `s.system.disconnect` reason.
    private var disconnectReason: String?
    /// A JOINEDBATTLE for a room we are not in came: the server sends everyone's rooms.
    private var seesAllMembers = false
    private var teams: [BattleID: Teams] = [:]
    private var sentAt: [Date] = []
    /// When the last command went to a SPADS room, to keep them spaced.
    private var lastSpads = Date.distantPast
    /// The open vote's yes count needed came from SPADS's own line, not an estimate.
    private var voteNeedKnown = false
    /// Lines no case handles, by command, since sign-in (the live test reports them).
    private var unhandled: [String: Int] = [:]

    private var bar: Bool { options.server == .bar }

    public init(options: Options = Options()) {
        self.options = options
    }

    /// A new user ID for BAR, `<uint32 decimal> <16 lowercase hex>`, as Chobby's is shaped.
    /// Random: made once per install and kept, so it says nothing about the phone.
    public static func newUserID() -> String {
        let hex = (0..<16).map { _ in String(Int.random(in: 0..<16), radix: 16) }.joined()
        return "\(UInt32.random(in: 0...UInt32.max)) \(hex)"
    }

    static func validUserID(_ s: String) -> Bool {
        guard let m = s.wholeMatch(of: #/(\d{1,10}) ([0-9a-f]{16})/#) else { return false }
        return UInt32(m.1) != nil
    }

    public nonisolated func events() -> AsyncStream<LobbyEvent> { hub.stream() }

    public var me: User? { myself }

    // MARK: Account

    public func signIn(name: String, password: String) async throws -> User {
        if bar {
            // BAR checks the name itself; a password is required, never the name instead.
            guard !name.isEmpty, !name.contains(where: \.isWhitespace) else { throw LobbyError.refused("Enter your BAR name") }
            guard !password.isEmpty else { throw LobbyError.refused("Enter your BAR password") }
            guard Self.validUserID(options.userID) else { throw LobbyError.refused("This phone has no BAR user ID") }
        } else {
            guard LocalLobby.validName(name) else { throw LobbyError.badName }
        }
        if let myself, myself.name == name, wantName == name, connection != nil { return myself }
        await disconnect()
        wantName = name
        self.password = bar || !password.isEmpty ? password : name
        hub.send(.connection(.connecting))
        do {
            try await connectAndLogin()
        } catch LobbyError.emailCodeNeeded where bar && connection != nil {
            // The line stays open: the code goes back on it.
            awaitingCode = true
            throw LobbyError.emailCodeNeeded
        } catch {
            wantName = nil
            await disconnect()
            hub.send(.connection(.signedOut))
            throw error
        }
        return myself!
    }

    /// BAR: the code from BAR's verification email, after `signIn` threw
    /// `emailCodeNeeded`. A wrong code throws `denied` and the line stays open for another try.
    public func confirmAgreement(code: String) async throws -> User {
        guard bar, awaitingCode, let c = connection, let name = wantName else { throw LobbyError.notSignedIn }
        let login = loginWaiter()
        send("CONFIRMAGREEMENT \(code.trimmingCharacters(in: .whitespacesAndNewlines))")
        do {
            _ = try await wait(login)
        } catch LobbyError.denied(let why) where connection != nil {
            throw LobbyError.denied(why)
        } catch {
            wantName = nil
            await disconnect()
            hub.send(.connection(.signedOut))
            throw error
        }
        awaitingCode = false
        loggedIn(c, name)
        return myself!
    }

    /// Teiserver's rule for a new name: letters, digits, `_ [ ]`, at most 20.
    public static let barNameRule = "Use letters, digits, _ [ ] only, up to 20"

    public static func validBarName(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 20 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_[]".contains($0)) }
    }

    /// BAR: makes an account with `REGISTER <name> <base64 MD5> <email>`, as Chobby and
    /// `lobby/bin/bar-register` do, on a line of its own that closes after. Sign in next:
    /// BAR then asks for the code it emailed (`emailCodeNeeded`). REGISTRATIONDENIED
    /// throws `denied` with BAR's reason.
    public func register(name: String, password: String, email: String) async throws {
        guard bar else { throw LobbyError.refused("Accounts are made on BAR's lobby") }
        guard Self.validBarName(name) else { throw LobbyError.refused(Self.barNameRule) }
        guard !password.isEmpty else { throw LobbyError.refused("Choose a password") }
        let mail = email.trimmingCharacters(in: .whitespaces)
        guard mail.contains("@"), !mail.contains(where: \.isWhitespace) else { throw LobbyError.refused("Enter your email address") }
        let c = LineConnection(host: options.host, port: options.port)
        try await c.start(timeout: options.timeout)
        defer { c.close() }
        let line = "REGISTER \(name) \(Self.hash(password)) \(mail)", timeout = options.timeout
        let answer = await withTaskGroup(of: Result<Void, Error>?.self) { g in
            g.addTask {
                for await l in c.lines {
                    let (cmd, rest) = SpringLobby.split(l)
                    switch cmd {
                    case "TASSERVER": c.send(line)
                    case "REGISTRATIONACCEPTED": return .success(())
                    case "REGISTRATIONDENIED": return .failure(LobbyError.denied(rest))
                    case "s.system.disconnect": return .failure(LobbyError.refused(rest))
                    default: break
                    }
                }
                return .failure(LobbyError.refused("Disconnected from the lobby"))
            }
            g.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1e9))
                return nil
            }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        guard let answer else { throw LobbyError.refused("No answer from the lobby") }
        try answer.get()
    }

    public func signOut() async {
        wantName = nil
        if myBattle != nil { connection?.send("LEAVEBATTLE") }
        connection?.send("EXIT")
        await disconnect()
        myself = nil
        myBattle = nil
        hub.send(.connection(.signedOut))
    }

    /// RENAMEACCOUNT: the lobby renames the account (the Tailscale binding moves, the old
    /// name is free), closes the line, and we sign in again as the new name.
    public func rename(to name: String) async throws -> User {
        // On BAR it would rename the real account: that is done on BAR's website.
        if bar { throw LobbyError.refused("Rename your account on BAR's website") }
        let me = try signedIn()
        guard LocalLobby.validName(name) else { throw LobbyError.badName }
        if name == me.name { return me }
        let done = expect { l in
            guard l.hasPrefix("SERVERMSG ") else { return nil }
            let m = String(l.dropFirst(10))
            if m.hasPrefix("Your account has been renamed") { return .ok }
            if m.hasPrefix("Failed to rename") {
                return .fail(.refused(m.hasSuffix("already exists.") ? "The name '\(name)' is taken" : m))
            }
            if m.hasPrefix("too many recent renames") { return .fail(.refused("Too many renames; try again later")) }
            if m.hasPrefix("Only ASCII") || m.hasPrefix("Username is") { return .fail(.badName) }
            return nil
        }
        // The lobby closes the line after a rename: no reconnect as the old name.
        wantName = nil
        send("RENAMEACCOUNT \(name)")
        do {
            _ = try await wait(done)
        } catch {
            if connection != nil { wantName = me.name }
            throw error
        }
        if myBattle != nil {
            myBattle = nil
            hub.send(.leftBattle(reason: ""))
        }
        return try await signIn(name: name, password: "")
    }

    private func connectAndLogin() async throws {
        guard let name = wantName else { throw LobbyError.notSignedIn }
        resetState()
        let c = LineConnection(host: options.host, port: options.port)
        connection = c
        let greeting = expect(timeout: options.timeout) { $0.hasPrefix("TASSERVER") ? .ok : nil }
        try await c.start(timeout: options.timeout)
        lastHeard = Date()
        reader = Task { [weak self] in
            for await line in c.lines { await self?.handle(line) }
            await self?.dropped(c)
        }
        _ = try await wait(greeting)
        let login = loginWaiter()
        if bar {
            // No telemetry: the client name and the install's random user ID only.
            send("LOGIN \(name) \(Self.hash(password)) 0 * \(options.clientName)\t\(options.userID)\tb sp")
        } else {
            c.send("LOGIN \(name) \(Self.hash(password)) 0 * \(options.agent)\t0\tb sp")
        }
        _ = try await wait(login)
        loggedIn(c, name)
    }

    /// Waits for the end of the login replies, or the refusal.
    private func loginWaiter() -> Pending {
        let bar = self.bar
        let p = expect(timeout: options.timeout) { l in
            if l.hasPrefix("LOGININFOEND") { return .ok }
            if l.hasPrefix("DENIED") {
                let why = String(l.dropFirst(7))
                return .fail(bar ? .denied(why) : .refused(why))
            }
            if bar, l == "AGREEMENTEND" { return .fail(.emailCodeNeeded) }
            if bar, l.hasPrefix("s.system.disconnect ") { return .fail(.refused(String(l.dropFirst(20)))) }
            return nil
        }
        loginWait = p
        return p
    }

    private func loggedIn(_ c: LineConnection, _ name: String) {
        myself = users[name] ?? User(id: name, name: name)
        loginDone = true
        stopQueue()
        startPinger()
        hub.send(.connection(.online))
        hub.send(.battles(summaries()))
        hub.send(.people(peopleList()))
        if bar {
            send("FRIENDLIST")
            send("FRIENDREQUESTLIST")
            return
        }
        c.send("FRIENDLIST")
        c.send("FRIENDREQUESTLIST")
        // The room bots' list lines; they say them again for whoever joins.
        c.send("JOIN \(options.roomsChannel)")
    }

    private func disconnect() async {
        pinger?.cancel(); pinger = nil
        reader?.cancel(); reader = nil
        stopQueue()
        awaitingCode = false
        connection?.close()
        connection = nil
        failWaiters(.refused("Disconnected from the lobby"))
    }

    private func resetState() {
        users = [:]; rawStatus = [:]; rooms = [:]; loginDone = false
        friendList = [:]; friendsPending = [:]
        seesAllMembers = false; teams = [:]; agreementLines = []; disconnectReason = nil
        unhandled = [:]
    }

    /// BAR's login queue: heartbeats until the queue lets us in.
    private func startQueue() {
        loginWait?.hold = true
        guard !queued else { return }
        queued = true
        hub.send(.loginQueued)
        let every = options.queueHeartbeat
        queueBeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(every * 1e9))
                guard let self, !Task.isCancelled else { return }
                await self.queueHeartbeat()
            }
        }
    }

    private func queueHeartbeat() {
        if queued, !loginDone { send("c.auth.login_queue_heartbeat") }
    }

    private func stopQueue() {
        queued = false
        queueBeat?.cancel(); queueBeat = nil
    }

    private func startPinger() {
        pinger?.cancel()
        let every = options.keepalive
        pinger = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(every * 1e9))
                guard let self, !Task.isCancelled else { return }
                await self.ping()
            }
        }
    }

    private func ping() {
        // Nothing heard for three pings: the line is dead even if TCP has not noticed.
        if Date().timeIntervalSince(lastHeard) > options.keepalive * 3 {
            connection?.close()
            return
        }
        send("PING")
    }

    /// The line dropped: tell the screens, then sign in again while the player wants to be.
    private func dropped(_ c: LineConnection) async {
        guard c === connection else { return }
        connection = nil
        pinger?.cancel()
        stopQueue()
        failWaiters(.refused("Disconnected from the lobby"))
        if awaitingCode {
            awaitingCode = false
            wantName = nil
            hub.send(.connection(.signedOut))
            return
        }
        guard wantName != nil, options.reconnect, !reconnecting else {
            if wantName != nil { hub.send(.connection(.offline(dropReason()))) }
            return
        }
        reconnecting = true
        defer { reconnecting = false }
        let battle = myBattle
        let joinedChannels = channels
        if battle != nil {
            myBattle = nil
            hub.send(.leftBattle(reason: "Lost the connection to the lobby"))
        }
        // BAR: tries at least `reconnectSpacing` apart (its login flood limits), doubling to 5 min.
        var wait = bar ? options.reconnectSpacing : 1.0
        let most = bar ? max(options.reconnectSpacing, 300) : 30
        while wantName != nil {
            hub.send(.connection(.offline(bar ? dropReason() : "Reconnecting")))
            try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            guard wantName != nil else { return }
            do {
                try await connectAndLogin()
                for ch in joinedChannels { send("JOIN \(ch)") }
                if let battle, rooms[battle] != nil { _ = try? await joinBattle(battle, password: nil) }
                return
            } catch let e as LobbyError where bar && (e == .emailCodeNeeded || { if case .denied = e { return true }; return false }()) {
                // Never again by itself: a refused sign-in waits for the player.
                connection?.close()
                connection = nil
                wantName = nil
                hub.send(.connection(.offline(e.description)))
                hub.send(.connection(.signedOut))
                return
            } catch {
                connection?.close()
                connection = nil
                wait = min(most, wait * 2)
            }
        }
    }

    /// The server's last reason for closing the line, if it gave one (BAR).
    private func dropReason() -> String {
        disconnectReason.map { "Disconnected from the lobby: \($0)" } ?? "Disconnected from the lobby"
    }

    // MARK: Battles

    public func battles() async throws -> [BattleSummary] {
        _ = try signedIn()
        return summaries()
    }

    /// BAR: rooms on another engine version, left out of the list as Chobby leaves them out.
    public var hiddenRooms: Int {
        bar ? rooms.values.filter { !runsHere($0.battle) && $0.battle.id != myBattle }.count : 0
    }

    /// The phone can play in this room: on our server always, on BAR only on our engine.
    private func runsHere(_ b: Battle) -> Bool {
        !bar || PhoneEngine.runs(b.engine, version: options.engineVersion)
    }

    /// Our lobby has autohost rooms only: take the lowest numbered empty one (a bot's
    /// room nobody is in, not in game, no password), or the one we are alone in, and
    /// become its boss. With a password the room gets it (`!password`), which makes it
    /// private: only those who know it, and those invited, get in. The title is the room's own.
    public func hostBattle(title: String, password: String?) async throws -> Battle {
        if bar { return try await hostSpadsRoom(password: password) }
        let me = try signedIn()
        let free = rooms.values.filter { r in
            let b = r.battle
            guard users[b.founder]?.isBot == true, !b.inGame else { return false }
            if b.id == myBattle { return b.users.allSatisfy { $0.id == me.id } }
            let people = r.info.map { $0.players + $0.specs } ?? b.users.count
            return people == 0 && !b.passworded && !b.locked
        }.sorted { ($0.battle.id == myBattle ? 0 : 1, $0.battle.id) < ($1.battle.id == myBattle ? 0 : 1, $1.battle.id) }
        guard let room = free.first else { throw LobbyError.refused("No free room: every room is in use") }
        if myBattle != room.battle.id { _ = try await joinBattle(room.battle.id, password: nil) }
        let b = try currentRoom().battle
        if !b.bosses.contains(me.id) {
            if let other = b.bosses.first { throw LobbyError.refused("\(other) is boss") }
            try await roomCommand("boss", ok: { $0 == "\(me.name) is now boss" })
        }
        if let password, !password.isEmpty { try await setRoomPassword(password) }
        return try currentRoom().battle
    }

    /// BAR: an empty SPADS room on our engine, taken with `!boss` as Chobby's quick host
    /// does. Other rooms' members are not sent, so a room whose spectator count is the
    /// founder alone counts as empty; once inside, the members are checked, and a room
    /// that is not empty after all is left for the next, three at most.
    private func hostSpadsRoom(password: String?) async throws -> Battle {
        let me = try signedIn()
        // SPADS's `!password` sets the player's own SPADS password, not the room's;
        // private rooms on BAR come from its cluster managers (not built).
        if let password, !password.isEmpty { throw LobbyError.refused("BAR's rooms take no password from the phone") }
        func alone(_ b: Battle) -> Bool { b.users.allSatisfy { $0.id == me.id } && !b.inGame }
        if let id = myBattle, let b = rooms[id]?.battle, alone(b) {
            if !b.bosses.contains(me.id) {
                try await spadsCommand("boss \(me.name)", inBattle: true, ok: { $0.hasPrefix("Boss mode enabled for \(me.name)") })
            }
            return try currentRoom().battle
        }
        let free = rooms.values.filter { r in
            let b = r.battle
            return users[b.founder]?.isBot == true && runsHere(b) && !b.inGame && !b.passworded && !b.locked
                && r.spectatorCount <= 1 && (!seesAllMembers || b.users.isEmpty)
        }.map(\.battle.id).sorted()
        for id in free.prefix(3) where rooms[id] != nil {
            let b = try await joinBattle(id, password: nil)
            if alone(b), b.bosses.isEmpty {
                do {
                    try await spadsCommand("boss \(me.name)", inBattle: true, ok: { $0.hasPrefix("Boss mode enabled for \(me.name)") })
                    return try currentRoom().battle
                } catch LobbyError.refused, LobbyError.voteStarted {
                    // Someone came in, or SPADS had a boss already: the next room.
                }
            }
            try await leaveBattle()
        }
        throw LobbyError.refused("No free room: every BAR room on this engine is in use")
    }

    /// The room's password (`!password`); nil opens the room again. Boss only. Not in
    /// LobbyService: hostBattle sets it.
    public func setRoomPassword(_ password: String?) async throws {
        if bar { throw LobbyError.refused("BAR's rooms take no password from the phone") }
        try requireBossOrOpen()
        if let password, !password.isEmpty {
            try await roomCommand("password \(password)", ok: { $0 == "The room has a password now" })
        } else {
            try await roomCommand("password", ok: { $0 == "The room is open: no password" })
        }
    }

    public func joinBattle(_ id: BattleID, password: String?) async throws -> Battle {
        let me = try signedIn()
        guard let room = rooms[id] else { throw LobbyError.noSuchBattle }
        if myBattle == id { return room.battle }
        if myBattle != nil { try await leaveBattle() }
        if room.battle.locked { throw LobbyError.battleLocked }
        guard runsHere(room.battle) else { throw LobbyError.refused("This room runs another engine (\(room.battle.engine))") }
        scriptPassword = Self.newScriptPassword()
        let pw = (password ?? "").isEmpty ? "empty" : password!
        let done = expect { l in
            if l.hasPrefix("REQUESTBATTLESTATUS") { return .ok }
            if l.hasPrefix("JOINBATTLEFAILED") {
                let why = String(l.dropFirst("JOINBATTLEFAILED ".count))
                if why.localizedCaseInsensitiveContains("full") { return .fail(.battleFull) }
                if why.localizedCaseInsensitiveContains("password") { return .fail(.wrongPassword) }
                if why == "Battle locked" { return .fail(.battleLocked) }
                return .fail(.refused(why))
            }
            return nil
        }
        joining = true
        defer { joining = false }
        send("JOINBATTLE \(id) \(pw) \(scriptPassword)")
        _ = try await wait(done)
        // A player on the emptier ally team, or a spectator when the room is full.
        let b = try currentRoom().battle
        var st = BattleStatus(ready: false, team: 0, allyTeam: emptiestAllyTeam(b, except: me.id), isPlayer: true,
                              sync: options.hasContent(b.map, b.game) ? .synced : .unsynced, side: myStatus.side)
        // Not counting us: our own JOINEDBATTLE entry has no status yet.
        if b.players.filter({ $0.id != me.id }).count + b.bots.count >= b.maxPlayers { st.isPlayer = false }
        // BAR: a room whose game runs is watched, as Chobby joins it (rejoinGame).
        if bar && b.inGame { st.isPlayer = false }
        myStatus = st
        myColour = freeColour(b)
        sendMyStatus()
        // The room's boss and bot profiles, answered privately. SPADS on BAR says its
        // state in BarManager lines instead.
        if !bar { send("SAYPRIVATE \(b.founder) !status") }
        updateMe(in: id)
        return try currentRoom().battle
    }

    public func leaveBattle() async throws {
        _ = try signedIn()
        guard let id = myBattle else { throw LobbyError.notInBattle }
        send("LEAVEBATTLE")
        myBattle = nil
        rooms[id]?.battle.bots = []
        rooms[id]?.battle.users.removeAll { $0.id == myself?.id }
        hub.send(.leftBattle(reason: "You left the battle"))
        hub.send(.battles(summaries()))
    }

    public func setMyStatus(_ status: BattleStatus, colour: TeamColour?) async throws {
        _ = try currentRoom()
        myStatus = status
        if let colour { myColour = colour }
        sendMyStatus()
    }

    public func addBot(shortName: String, version: String?, options botOptions: [String: String],
                       status: BattleStatus) async throws -> BattleBot {
        let b = try currentRoom().battle
        guard b.playerCount < b.maxPlayers else { throw LobbyError.battleFull }
        let base = shortName.hasSuffix("AI") ? String(shortName.dropLast(2)) : shortName
        var n = 1
        while b.bots.contains(where: { $0.name == "\(base)\(n)" }) { n += 1 }
        let name = "\(base)\(n)"
        var s = status
        s.isPlayer = true
        s.ready = true
        s.sync = .synced
        let lib = shortName + (version.map { "|\($0)" } ?? "")
        let done = expect { l in l.hasPrefix("ADDBOT \(b.id) \(name) ") ? .ok : nil }
        send("ADDBOT \(name) \(Self.encode(s)) \(Self.encode(freeColour(b))) \(lib)")
        _ = try await wait(done)
        if let p = botOptions["profile"], p != "hard" {
            try await roomCommand("aiProfile \(name) {\"profile\":\"\(p)\"}", ok: { $0 == "\(name) plays \(p)" })
        }
        guard let bot = try currentRoom().battle.bots.first(where: { $0.name == name }) else {
            throw LobbyError.refused("The bot was removed")
        }
        return bot
    }

    public func updateBot(_ bot: BattleBot) async throws {
        let b = try currentRoom().battle
        guard let old = b.bots.first(where: { $0.name == bot.name }) else { throw LobbyError.noSuchUser }
        try requireOwnerOrBoss(b, owner: old.owner)
        if old.status != bot.status || old.colour != bot.colour {
            var s = bot.status
            s.isPlayer = true
            let done = expect { l in l.hasPrefix("UPDATEBOT \(b.id) \(bot.name) ") ? .ok : nil }
            send("UPDATEBOT \(bot.name) \(Self.encode(s)) \(Self.encode(bot.colour))")
            _ = try await wait(done)
        }
        if let p = bot.options["profile"], p != old.options["profile"] {
            try await roomCommand("aiProfile \(bot.name) {\"profile\":\"\(p)\"}", ok: { $0 == "\(bot.name) plays \(p)" })
        }
    }

    public func removeBot(name: String) async throws {
        let b = try currentRoom().battle
        guard let bot = b.bots.first(where: { $0.name == name }) else { throw LobbyError.noSuchUser }
        try requireOwnerOrBoss(b, owner: bot.owner)
        let done = expect { l in l.hasPrefix("REMOVEBOT \(b.id) \(name)") ? .ok : nil }
        send("REMOVEBOT \(name)")
        _ = try await wait(done)
    }

    // MARK: Asks to the room

    public func setMap(_ map: String) async throws {
        try requireBossOrOpen()
        if bar {
            try await spadsCommand("map \(map)", ok: { $0.hasPrefix("Map changed") || $0.hasPrefix("Map is already set to ") })
            return
        }
        try await roomCommand("map \(map)", ok: { $0.hasPrefix("Map is now ") })
    }

    public func setModOptions(_ opts: [String: String]) async throws {
        try requireBossOrOpen()
        for (k, v) in opts.sorted(by: { $0.key < $1.key }) {
            if bar {
                // "Battle setting changed (k=v)", or by name in the room; SPADS lowercases k.
                let key = k.lowercased()
                try await spadsCommand("bset \(k) \(v)", ok: {
                    let t = $0.lowercased()
                    return t.hasPrefix("battle setting changed") && t.contains("(\(key)=")
                        || t.hasPrefix("battle setting \"\(key)\" is already set")
                })
                continue
            }
            try await roomCommand("bset \(k) \(v)", ok: { $0 == "\(k.lowercased()) = \(v)" })
        }
    }

    public func setStartBox(_ box: StartBox?, allyTeam: Int) async throws {
        try requireBossOrOpen()
        let team = allyTeam + 1
        if bar {
            // SPADS says nothing on success, only the start box lines.
            if let box {
                func c(_ v: Double) -> Int { Int((min(1, max(0, v)) * 200).rounded()) }
                try await spadsCommand("addbox \(c(box.left)) \(c(box.top)) \(c(box.right)) \(c(box.bottom)) \(team)",
                                       okLine: { $0.hasPrefix("ADDSTARTRECT \(allyTeam) ") })
            } else {
                try await spadsCommand("clearbox \(team)", okLine: { $0 == "REMOVESTARTRECT \(allyTeam)" })
            }
            return
        }
        if let box {
            func c(_ v: Double) -> Int { Int((min(1, max(0, v)) * 200).rounded()) }
            try await roomCommand("addbox \(c(box.left)) \(c(box.top)) \(c(box.right)) \(c(box.bottom)) \(team)",
                                  ok: { $0 == "Start box for team \(team) set" })
        } else {
            try await roomCommand("clearbox \(team)", ok: { $0 == "Start box \(team) cleared" })
        }
    }

    public func force(_ name: String, status: BattleStatus) async throws {
        try requireBossOrOpen()
        let b = try currentRoom().battle
        if let bot = b.bots.first(where: { $0.name == name }) {
            if bot.status.allyTeam != status.allyTeam {
                try await forceAndWait("force \(name) team \(status.allyTeam + 1)", update: "UPDATEBOT \(b.id) \(name) ")
            }
            if bot.status.handicap != status.handicap {
                try await forceAndWait("force \(name) bonus \(status.handicap)", update: "UPDATEBOT \(b.id) \(name) ")
            }
        } else if let u = b.users.first(where: { $0.user.name == name }) {
            if !status.isPlayer {
                if u.status.isPlayer { try await forceAndWait("force \(name) spec", update: "CLIENTBATTLESTATUS \(name) ") }
                return
            }
            if u.status.allyTeam != status.allyTeam {
                try await forceAndWait("force \(name) team \(status.allyTeam + 1)", update: "CLIENTBATTLESTATUS \(name) ")
            }
            if u.status.handicap != status.handicap {
                try await forceAndWait("force \(name) bonus \(status.handicap)", update: "CLIENTBATTLESTATUS \(name) ")
            }
        } else {
            throw LobbyError.noSuchUser
        }
    }

    public func kick(_ name: String) async throws {
        try requireBossOrOpen()
        let b = try currentRoom().battle
        guard b.user(name) != nil else { throw LobbyError.noSuchUser }
        if bar {
            // SPADS takes !kick in the room only ("cannot be used in private").
            try await spadsCommand("kick \(name)", inBattle: true, okLine: { $0 == "LEFTBATTLE \(b.id) \(name)" })
            return
        }
        try await roomCommand("kick \(name)", okLine: { $0 == "LEFTBATTLE \(b.id) \(name)" })
    }

    /// Asks the room to start. Returns once the room accepted; gameStarting follows when
    /// the game host is up (about 10 s).
    public func start() async throws {
        try requireBossOrOpen()
        func names(_ why: String) -> [String] {
            let list = why.drop { $0 != ":" }.dropFirst().split(separator: ".").first ?? ""
            return list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if bar {
            try await spadsStart("start")
            return
        }
        do {
            try await roomCommand("start", ok: { $0.hasPrefix("Starting ") }, timeout: 30)
        } catch LobbyError.refused(let why) where why.hasPrefix("Not synced") {
            throw LobbyError.unsynced(names(why))
        } catch LobbyError.refused(let why) where why.hasPrefix("Not ready") {
            throw LobbyError.notReady(names(why))
        }
    }

    /// `!forcestart`: starts with players who are not ready or not synced.
    public func forceStart() async throws {
        try requireBossOrOpen()
        if bar { try await spadsStart("forcestart"); return }
        try await roomCommand("forcestart", ok: { $0.hasPrefix("Starting ") }, timeout: 30)
    }

    /// `!cv start` (or forcestart) from a player who is not boss: the room opens a vote
    /// and says so, or starts at once when this player is the only one needed.
    public func callStartVote(force: Bool) async throws {
        let me = try signedIn()
        func names(_ why: String) -> [String] {
            let list = why.drop { $0 != ":" }.dropFirst().split(separator: ".").first ?? ""
            return list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if bar {
            // SPADS's own vote is the outcome asked for here; a lone player starts at once.
            do { try await spadsStart("cv \(force ? "forcestart" : "start")") } catch LobbyError.voteStarted {}
            return
        }
        do {
            try await roomCommand("cv \(force ? "forcestart" : "start")", ok: {
                $0.hasPrefix("\(me.name) called a vote") || $0.hasPrefix("Starting ")
            }, timeout: 30)
        } catch LobbyError.refused(let why) where why.hasPrefix("Not synced") {
            throw LobbyError.unsynced(names(why))
        } catch LobbyError.refused(let why) where why.hasPrefix("Not ready") {
            throw LobbyError.notReady(names(why))
        }
    }

    /// `!vote y` or `!vote n` on the room's open vote.
    public func vote(_ yes: Bool) async throws {
        let me = try signedIn()
        if bar {
            // SPADS answers a vote with the vote's state, or its end.
            try await spadsCommand("vote \(yes ? "y" : "n")", ok: { $0.hasPrefix("Vote in progress") || $0.hasPrefix("Vote for command") })
            return
        }
        try await roomCommand("vote \(yes ? "y" : "n")", ok: { $0.hasPrefix("\(me.name) votes ") })
    }

    /// Chobby's Rejoin (Interface:RejoinBattle): connect to the running game with the
    /// script password this room join was made with. On BAR it says `!joinas spec` in the
    /// room first, as Chobby's BAR lobby does: SPADS then adds us to the running game
    /// (`/adduser` with our script password), which a player who was not in the start
    /// script needs before the engine lets them in. A player of the game is already in.
    public func rejoinGame() async throws {
        var r = try currentRoom()
        guard r.battle.inGame, let me = myself else { throw LobbyError.refused("No game is running in this room") }
        if bar {
            try await spadsCommand("joinas spec", inBattle: true, ok: {
                $0.hasPrefix("Adding user \(me.name) as spectator") || $0.contains("\"\(me.name)\" has already been added")
            })
            r = try currentRoom()
            guard r.battle.inGame else { throw LobbyError.refused("The game has ended") }
        }
        hub.send(.gameStarting(GameLaunch(host: r.ip, port: r.port, playerName: me.name,
                                          scriptPassword: scriptPassword, spectator: !myStatus.isPlayer)))
    }

    /// `!boss <name>` hands the room over; `!unboss` leaves it with no boss.
    public func setBoss(_ user: UserID?) async throws {
        try requireBossOrOpen()
        if bar {
            // SPADS takes these in the room only, from a player. `!unboss *` ends boss mode.
            if let user {
                guard try currentRoom().battle.user(user) != nil else { throw LobbyError.noSuchUser }
                try await spadsCommand("boss \(user)", inBattle: true, ok: { $0.hasPrefix("Boss mode enabled for \(user)") })
            } else {
                try await spadsCommand("unboss *", inBattle: true, ok: { $0.hasPrefix("Boss mode disabled") })
            }
            return
        }
        if let user {
            guard try currentRoom().battle.user(user) != nil else { throw LobbyError.noSuchUser }
            try await roomCommand("boss \(user)", ok: { $0 == "\(user) is now boss" })
        } else {
            try await roomCommand("unboss", ok: { $0.hasPrefix("No boss") })
        }
    }

    /// Ends the room's running game (`!stop`). Not in LobbyService: our room only.
    public func stopGame() async throws {
        _ = try currentRoom()
        if bar { throw LobbyError.refused("Only our own rooms stop from the phone") }
        try await roomCommand("stop", ok: { $0.hasPrefix("Game ended") }, timeout: 30)
    }

    // MARK: Chat

    public func say(_ text: String, to target: ChatTarget) async throws {
        _ = try signedIn()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !t.isEmpty else { return }
        let action = t.hasPrefix("/me ")
        let body = action ? String(t.dropFirst(4)) : t
        switch target {
        case .battle(let id):
            guard id == myBattle else { throw LobbyError.notInBattle }
            send(action ? "SAYBATTLEEX \(body)" : "SAYBATTLE \(body)")
        case .channel(let c):
            guard channels.contains(c) else { throw LobbyError.refused("Not in #\(c)") }
            send(action ? "SAYEX \(c) \(body)" : "SAY \(c) \(body)")
        case .direct(let u):
            guard users[u] != nil else { throw LobbyError.refused("\(u) is not online") }
            send(action ? "SAYPRIVATEEX \(u) \(body)" : "SAYPRIVATE \(u) \(body)")
        case .party:
            throw LobbyError.refused("This lobby has no parties")
        }
    }

    public func history(_ target: ChatTarget) async throws -> [ChatMessage] {
        _ = try signedIn()
        return chat[target] ?? []
    }

    public func joinChannel(_ name: String) async throws {
        _ = try signedIn()
        let ch = name.hasPrefix("#") ? String(name.dropFirst()) : name
        if channels.contains(ch) { return }
        let done = expect { l in
            if l == "JOIN \(ch)" { return .ok }
            if l.hasPrefix("JOINFAILED") { return .fail(.refused(String(l.dropFirst(11)))) }
            return nil
        }
        send("JOIN \(ch)")
        _ = try await wait(done)
    }

    public func leaveChannel(_ name: String) async throws {
        _ = try signedIn()
        send("LEAVE \(name)")
        channels.remove(name)
    }

    // MARK: Friends (uberserver's own list)

    public func friends() async throws -> [Friend] {
        _ = try signedIn()
        let done = expect { $0 == "FRIENDREQUESTLISTEND" ? .ok : nil }
        send("FRIENDLIST")
        send("FRIENDREQUESTLIST")
        _ = try await wait(done)
        return friendsSorted()
    }

    /// uberserver lists only who is online; friends who are not are added as offline.
    public func people() async throws -> [User] {
        _ = try signedIn()
        return peopleList()
    }

    public func addFriend(name: String) async throws {
        _ = try signedIn()
        guard LocalLobby.validName(name) else { throw LobbyError.noSuchUser }
        // uberserver answers only a refusal; silence for a second is success.
        let done = expect(timeout: 1.5, silenceIsOK: true) { l in
            guard l.hasPrefix("SERVERMSG ") else { return nil }
            let msg = String(l.dropFirst(10))
            if msg.hasPrefix("No such user") { return .fail(.noSuchUser) }
            if msg.hasPrefix("Already friends") || msg.hasPrefix("Can't send friend") { return .fail(.refused(msg)) }
            return nil
        }
        send("FRIENDREQUEST userName=\(name)")
        _ = try await wait(done)
        if friendList[name] == nil {
            friendList[name] = Friend(user: users[name] ?? User(id: name, name: name), status: .requestSent)
            hub.send(.friends(friendsSorted()))
        }
    }

    public func answerFriend(_ id: UserID, accept: Bool) async throws {
        _ = try signedIn()
        guard let f = friendList[id], f.status == .requestReceived else { throw LobbyError.noSuchUser }
        if accept {
            let done = expect { $0 == "FRIEND userName=\(id)" ? .ok : nil }
            send("ACCEPTFRIENDREQUEST userName=\(id)")
            _ = try await wait(done)
        } else {
            send("DECLINEFRIENDREQUEST userName=\(id)")
            friendList[id] = nil
            hub.send(.friends(friendsSorted()))
        }
    }

    public func removeFriend(_ id: UserID) async throws {
        _ = try signedIn()
        if friendList[id]?.status == .friend {
            let done = expect { $0 == "UNFRIEND userName=\(id)" ? .ok : nil }
            send("UNFRIEND userName=\(id)")
            _ = try await wait(done)
        } else {
            friendList[id] = nil
            hub.send(.friends(friendsSorted()))
        }
    }

    // MARK: Parties and invites

    public nonisolated var hasParties: Bool { false }
    /// The room bot's `invite` on our server; BAR's rooms have none.
    public nonisolated var hasRoomInvites: Bool { options.server != .bar }
    /// BAR gives our honest client name `:full` data: no other room's members or statuses
    /// (docs/cross-play.md, Where a friend is). Our own lobby sends everything.
    public nonisolated var knowsWhereUsersAre: Bool { options.server != .bar }

    public func createParty() async throws -> Party {
        throw LobbyError.refused("This lobby has no parties")
    }

    public func leaveParty() async throws {}

    /// Asks the room to invite a player: they get a line in the lobby if online and a push
    /// on every phone their Tailscale login registered (docs/lobby-protocol.md, Invites).
    public func invite(_ user: UserID, to target: Invite.Target) async throws {
        _ = try signedIn()
        guard case .battle(let id) = target else { throw LobbyError.refused("This lobby has no parties") }
        if bar { throw LobbyError.refused("BAR's rooms have no invites") }
        guard let room = rooms[id] else { throw LobbyError.noSuchBattle }
        try await roomCommand("invite \(user)", founder: room.battle.founder, privateOK: { $0.hasPrefix("Invited ") })
    }

    public func answerInvite(_ id: String, accept: Bool) async throws {
        _ = try signedIn()
        guard let inv = invites.removeValue(forKey: id) else { throw LobbyError.noSuchInvite }
        hub.send(.inviteGone(id: id))
        guard accept, case .battle(let b) = inv.target else { return }
        _ = try await joinBattle(b, password: nil)
    }

    // MARK: Lines from the lobby

    func handle(_ line: String) {
        lastHeard = Date()
        let (cmd, rest) = Self.split(line)
        switch cmd {
        case "ACCEPTED":
            myself = User(id: rest, name: rest)
        case "ADDUSER":
            let w = rest.split(separator: " ", maxSplits: 3).map(String.init)
            guard let name = w.first else { break }
            var u = users[name] ?? User(id: name, name: name)
            if w.count > 1 { u.country = w[1] }
            // The agent: the phone app says BAR-iOS (on BAR, its client name); anything
            // else is a PC lobby.
            if w.count > 3 { u.isPC = !w[3].hasPrefix(bar ? options.clientName : "BAR-iOS") }
            u.online = true
            u.since = Date()
            users[name] = u
            peopleChanged()
        case "REMOVEUSER":
            users[rest] = nil
            // Forget the status too: a bot that comes back (bar-room restarted) gets
            // ADDUSER before its CLIENTSTATUS, and only a status change sends the people
            // list again. With the old status kept it stayed counted as a person.
            rawStatus[rest] = nil
            if loginDone, friendList[rest] != nil { hub.send(.friends(friendsSorted())) }
            peopleChanged()
        case "CLIENTSTATUS":
            let w = rest.split(separator: " ")
            guard w.count >= 2, let s = Int(w[1]) else { break }
            clientStatus(String(w[0]), s)
        case "BATTLEOPENED":
            battleOpened(line)
        case "UPDATEBATTLEINFO":
            let w = rest.split(separator: " ", maxSplits: 4).map(String.init)
            guard w.count >= 5, let id = Int(w[0]), rooms[id] != nil else { break }
            rooms[id]!.spectatorCount = Int(w[1]) ?? 0
            rooms[id]!.battle.locked = w[2] != "0"
            if rooms[id]!.battle.map != w[4] {
                rooms[id]!.battle.map = w[4]
                if id == myBattle { syncChanged() }
            }
            changed(id)
        case "BATTLECLOSED":
            guard let id = Int(rest) else { break }
            rooms[id] = nil
            if id == myBattle {
                myBattle = nil
                hub.send(.leftBattle(reason: "The room closed"))
            }
            if loginDone { hub.send(.battles(summaries())) }
        case "JOINEDBATTLE":
            let w = rest.split(separator: " ").map(String.init)
            guard w.count >= 2, let id = Int(w[0]), rooms[id] != nil else { break }
            let name = w[1]
            if bar, id != myBattle, name != myself?.name { seesAllMembers = true }
            users[name, default: User(id: name, name: name)].battleID = id
            if name == myself?.name, w.count > 2 { scriptPassword = w[2] }
            if name != rooms[id]!.battle.founder, rooms[id]!.battle.user(name) == nil {
                rooms[id]!.battle.users.append(BattleUser(user: users[name]!, status: BattleStatus(),
                                                          colour: TeamColour(0.5, 0.5, 0.5)))
                if id == myBattle, loginDone, name != myself?.name { system("\(name) joined", in: id) }
            }
            changed(id)
        case "LEFTBATTLE":
            let w = rest.split(separator: " ").map(String.init)
            guard w.count >= 2, let id = Int(w[0]), rooms[id] != nil else { break }
            users[w[1]]?.battleID = nil
            rooms[id]!.battle.users.removeAll { $0.id == w[1] }
            rooms[id]!.battle.bots.removeAll { $0.owner == w[1] }
            rooms[id]!.battle.bosses.removeAll { $0 == w[1] }
            if id == myBattle { system("\(w[1]) left", in: id) }
            changed(id)
        case "JOINBATTLE":
            guard let id = Int(rest.split(separator: " ").first ?? ""), rooms[id] != nil else { break }
            myBattle = id
            // BAR without full data: the room's members come as CLIENTBATTLESTATUS next.
            if bar, !seesAllMembers { rooms[id]!.battle.users = [] }
            rooms[id]!.battle.bots = []
            rooms[id]!.battle.modOptions = [:]
            rooms[id]!.battle.startBoxes = [:]
            rooms[id]!.battle.bosses = []
            rooms[id]!.battle.vote = nil
            botProfiles = [:]
        case "FORCEQUITBATTLE":
            if let id = myBattle {
                rooms[id]?.battle.users.removeAll { $0.id == myself?.id }
                myBattle = nil
                hub.send(.leftBattle(reason: "You were removed from the battle"))
                hub.send(.battles(summaries()))
            }
        case "REQUESTBATTLESTATUS":
            if loginDone, myBattle != nil, !joining { sendMyStatus() }
        case "CLIENTBATTLESTATUS":
            let w = rest.split(separator: " ")
            guard w.count >= 3, let id = myBattle, let s = Int(w[1]), let c = Int(w[2]) else { break }
            let name = String(w[0])
            // BAR sends no JOINEDBATTLE for who was in the room before us, only their status.
            if bar, rooms[id]?.battle.user(name) == nil, name != rooms[id]?.battle.founder {
                users[name, default: User(id: name, name: name)].battleID = id
                rooms[id]?.battle.users.append(BattleUser(user: users[name]!, status: BattleStatus(),
                                                          colour: TeamColour(0.5, 0.5, 0.5)))
            }
            if let i = rooms[id]?.battle.users.firstIndex(where: { $0.id == name }) {
                rooms[id]!.battle.users[i].status = Self.decode(s)
                rooms[id]!.battle.users[i].colour = Self.decodeColour(c)
            }
            if name == myself?.name { myStatus = Self.decode(s); myColour = Self.decodeColour(c) }
            changed(id)
        case "ADDBOT":
            // ADDBOT <battle> <name> <owner> <status> <colour> <lib>
            let w = rest.split(separator: " ", maxSplits: 5).map(String.init)
            guard w.count >= 5, let id = Int(w[0]), id == myBattle, let s = Int(w[3]), let c = Int(w[4]) else { break }
            let lib = w.count > 5 ? w[5] : "BARb"
            let parts = lib.split(separator: "|", maxSplits: 1).map(String.init)
            let bot = BattleBot(shortName: parts[0], version: parts.count > 1 ? parts[1] : nil, name: w[1], owner: w[2],
                                status: Self.decode(s), colour: Self.decodeColour(c),
                                options: ["profile": botProfiles[w[1]] ?? "hard"])
            rooms[id]!.battle.bots.removeAll { $0.name == bot.name }
            rooms[id]!.battle.bots.append(bot)
            changed(id)
        case "UPDATEBOT":
            let w = rest.split(separator: " ").map(String.init)
            guard w.count >= 4, let id = Int(w[0]), id == myBattle, let s = Int(w[2]), let c = Int(w[3]),
                  let i = rooms[id]?.battle.bots.firstIndex(where: { $0.name == w[1] }) else { break }
            rooms[id]!.battle.bots[i].status = Self.decode(s)
            rooms[id]!.battle.bots[i].colour = Self.decodeColour(c)
            changed(id)
        case "REMOVEBOT":
            let w = rest.split(separator: " ").map(String.init)
            guard w.count >= 2, let id = Int(w[0]), id == myBattle else { break }
            rooms[id]!.battle.bots.removeAll { $0.name == w[1] }
            changed(id)
        case "SETSCRIPTTAGS":
            guard let id = myBattle else { break }
            for tag in rest.split(separator: "\t") {
                let kv = tag.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2, kv[0].lowercased().hasPrefix("game/modoptions/") else { continue }
                rooms[id]?.battle.modOptions[String(kv[0].dropFirst("game/modoptions/".count)).lowercased()] = kv[1]
            }
            changed(id)
        case "REMOVESCRIPTTAGS":
            guard let id = myBattle else { break }
            for key in rest.split(separator: " ") where key.lowercased().hasPrefix("game/modoptions/") {
                rooms[id]?.battle.modOptions[String(key.dropFirst("game/modoptions/".count)).lowercased()] = nil
            }
            changed(id)
        case "ADDSTARTRECT":
            let w = rest.split(separator: " ").compactMap { Double($0) }
            guard w.count == 5, let id = myBattle else { break }
            rooms[id]?.battle.startBoxes[Int(w[0])] = StartBox(left: w[1] / 200, top: w[2] / 200,
                                                              right: w[3] / 200, bottom: w[4] / 200)
            changed(id)
        case "REMOVESTARTRECT":
            guard let id = myBattle, let ally = Int(rest) else { break }
            rooms[id]?.battle.startBoxes[ally] = nil
            changed(id)
        case "SAIDBATTLE", "SAIDBATTLEEX":
            var (from, text) = Self.split(rest)
            guard let id = myBattle else { break }
            let isRoom = from == rooms[id]?.battle.founder
            if bar {
                // SPADS's room state; anyone else's line like it is plain chat.
                if isRoom, cmd == "SAIDBATTLEEX", text.hasPrefix("* BarManager|") {
                    barManager(String(text.dropFirst("* BarManager|".count)), in: id)
                    break
                }
                // SPADS says everything as `* <text>`.
                if isRoom, cmd == "SAIDBATTLEEX", text.hasPrefix("* ") {
                    text = String(text.dropFirst(2))
                    spadsSaid(text, in: id)
                }
            } else if isRoom {
                roomSaid(text, in: id)
            }
            post(ChatMessage(id: nextID("m"), target: .battle(id), from: users[from] ?? User(id: from, name: from),
                             text: text, at: Date(), isAction: cmd == "SAIDBATTLEEX" && !isRoom, isSystem: isRoom))
        case "SAID", "SAIDEX":
            let w = rest.split(separator: " ", maxSplits: 2).map(String.init)
            guard w.count == 3 else { break }
            if w[0] == options.roomsChannel { roomLine(from: w[1], w[2]); break }
            post(ChatMessage(id: nextID("m"), target: .channel(w[0]), from: users[w[1]] ?? User(id: w[1], name: w[1]),
                             text: w[2], at: Date(), isAction: cmd == "SAIDEX", isSystem: false))
        case "SAIDPRIVATE", "SAIDPRIVATEEX":
            let (from, text) = Self.split(rest)
            if users[from]?.isBot == true, roomPrivate(from: from, text) { break }
            post(ChatMessage(id: nextID("m"), target: .direct(from), from: users[from] ?? User(id: from, name: from),
                             text: text, at: Date(), isAction: cmd == "SAIDPRIVATEEX", isSystem: false))
        case "SAYPRIVATE", "SAYPRIVATEEX":
            // The lobby's copy of what we sent.
            let (to, text) = Self.split(rest)
            if text.hasPrefix("!"), users[to]?.isBot == true { break }
            if let me = myself {
                post(ChatMessage(id: nextID("m"), target: .direct(to), from: me, text: text, at: Date(),
                                 isAction: cmd == "SAYPRIVATEEX", isSystem: false))
            }
        case "JOIN":
            if rest != options.roomsChannel { channels.insert(rest) }
        case "LEFT":
            let w = rest.split(separator: " ")
            if w.count >= 2, String(w[1]) == myself?.name { channels.remove(String(w[0])) }
        case "FORCELEAVECHANNEL":
            if let ch = rest.split(separator: " ").first { channels.remove(String(ch)) }
        case "FRIENDLISTBEGIN":
            friendsPending = friendList.filter { $0.value.status != .friend }
        case "FRIENDLIST", "FRIENDREQUESTLIST":
            guard let name = Self.tag(rest, "userName") else { break }
            friendsPending[name] = Friend(user: users[name] ?? User(id: name, name: name),
                                          status: cmd == "FRIENDLIST" ? .friend : .requestReceived)
        case "FRIENDREQUESTLISTBEGIN":
            friendsPending = friendsPending.filter { $0.value.status != .requestReceived }
        case "FRIENDLISTEND", "FRIENDREQUESTLISTEND":
            friendList = friendsPending
            hub.send(.friends(friendsSorted()))
        case "FRIENDREQUEST":
            guard let name = Self.tag(rest, "userName") else { break }
            friendList[name] = Friend(user: users[name] ?? User(id: name, name: name), status: .requestReceived)
            hub.send(.friends(friendsSorted()))
        case "FRIEND":
            guard let name = Self.tag(rest, "userName") else { break }
            friendList[name] = Friend(user: users[name] ?? User(id: name, name: name), status: .friend)
            hub.send(.friends(friendsSorted()))
        case "UNFRIEND":
            guard let name = Self.tag(rest, "userName") else { break }
            friendList[name] = nil
            hub.send(.friends(friendsSorted()))
        case "QUEUED" where bar && !loginDone:
            startQueue()
        case "AGREEMENT" where bar:
            agreementLines.append(rest)
        case "AGREEMENTEND" where bar:
            let text = agreementLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            agreementLines = []
            hub.send(.emailCodeNeeded(agreement: text))
        case "s.system.disconnect" where bar:
            disconnectReason = rest
            // Our account signed in elsewhere (newest wins): stop, or the two would take
            // it back and forth.
            if rest == "Logged out", loginDone {
                wantName = nil
                if myBattle != nil { myBattle = nil; hub.send(.leftBattle(reason: "")) }
                hub.send(.signedInElsewhere(device: "another device"))
            }
        case "s.battle.teams" where bar:
            battleTeams(rest)
        case "s.battle.update_lobby_title" where bar:
            let w = rest.split(separator: "\t", maxSplits: 1).map(String.init)
            guard w.count == 2, let id = Int(w[0]), rooms[id] != nil else { break }
            rooms[id]!.battle.title = w[1]
            changed(id)
        case "SERVERMSG" where !bar:
            // Newest sign-in wins: another device of ours took the name. Stop here, or
            // the two devices would take it back and forth.
            if rest.hasPrefix("Signed in on "), loginDone {
                let device = String(rest.dropFirst("Signed in on ".count))
                wantName = nil
                if myBattle != nil { myBattle = nil; hub.send(.leftBattle(reason: "")) }
                hub.send(.signedInElsewhere(device: device))
            }
        default:
            unhandled[cmd, default: 0] += 1
        }
        settle(line)
    }

    private func battleOpened(_ line: String) {
        // BATTLEOPENED <id> <type> <nat> <founder> <ip> <port> <max> <passworded> <rank> <maphash> <engine>\t<version>\t<map>\t<title>\t<game>
        let parts = line.components(separatedBy: "\t")
        let head = parts[0].split(separator: " ").map(String.init)
        guard head.count >= 11, parts.count >= 5, let id = Int(head[1]) else { return }
        let founder = head[4]
        let b = Battle(id: id, title: parts[3], founder: founder, bosses: [], map: parts[2], game: parts[4],
                       engine: "\(head.count > 11 ? head[11] : "spring") \(parts[1])".trimmingCharacters(in: .whitespaces),
                       maxPlayers: Int(head[7]) ?? 16, passworded: head[8] != "0", locked: false,
                       inGame: users[founder]?.inGame ?? false, users: [], bots: [], modOptions: [:], startBoxes: [:])
        rooms[id] = Room(battle: b, ip: head[5], port: Int(head[6]) ?? 8452)
        applyTeams(id)
        users[founder, default: User(id: founder, name: founder)].battleID = id
        if loginDone { hub.send(.battles(summaries())) }
    }

    private func clientStatus(_ name: String, _ s: Int) {
        // Seen before, after sign in: an in-game change now is the game starting now.
        let watched = loginDone && rawStatus[name] != nil
        let old = rawStatus[name] ?? 0
        rawStatus[name] = s
        var u = users[name] ?? User(id: name, name: name)
        if (old & 3) != (s & 3) { u.since = Date() }
        u.inGame = s & 1 != 0
        u.away = s & 2 != 0
        u.isBot = s & 64 != 0
        u.rank = (s >> 2) & 7
        users[name] = u
        if (old & 0x47) != (s & 0x47) { peopleChanged() }
        if name == myself?.name { myself = u }
        for (id, r) in rooms where r.battle.founder == name {
            rooms[id]!.battle.inGame = u.inGame
            // BAR sends no start time for other rooms: the moment we saw the founder go in
            // game stands for it. Rooms already running at sign in have none.
            if bar, old & 1 != s & 1 { rooms[id]!.battle.startedAt = u.inGame && watched ? Date() : nil }
            if id == myBattle, loginDone, old & 1 == 0, u.inGame, let me = myself {
                // The room's game host is up: everyone who was in the room joins it.
                hub.send(.gameStarting(GameLaunch(host: r.ip, port: r.port, playerName: me.name,
                                                  scriptPassword: scriptPassword, spectator: !myStatus.isPlayer)))
            }
            changed(id)
        }
        if let i = rooms[u.battleID ?? -1]?.battle.users.firstIndex(where: { $0.id == name }) {
            rooms[u.battleID!]!.battle.users[i].user = u
        }
    }

    /// What the room says publicly: boss changes and bot profiles.
    private func roomSaid(_ text: String, in id: BattleID) {
        if text.hasSuffix(" is now boss") {
            rooms[id]?.battle.bosses = [String(text.dropLast(" is now boss".count))]
            changed(id)
        } else if text.hasPrefix("No boss") || text.hasPrefix("The boss left") {
            rooms[id]?.battle.bosses = []
            changed(id)
        } else if text.hasPrefix("Vote passed") || text.hasPrefix("Vote failed") {
            rooms[id]?.battle.vote = nil
            changed(id)
        } else if let m = text.wholeMatch(of: #/(\S+) plays (\S+)/#) {
            setProfile(String(m.1), String(m.2), in: id)
        }
    }

    /// A private line from a bot account. True when it was an answer the screens need not see.
    private func roomPrivate(from: String, _ text: String) -> Bool {
        if let m = text.wholeMatch(of: #/(\S+) invites you to room (\d+)(?:: (.*))?/#), let bid = Int(m.2) {
            let sender = String(m.1)
            let inv = Invite(id: "invite-\(sender)-\(bid)", from: users[sender] ?? User(id: sender, name: sender),
                             target: .battle(bid), title: m.3.map(String.init) ?? rooms[bid]?.battle.title ?? "a game",
                             at: Date())
            invites[inv.id] = inv
            hub.send(.invite(inv))
            return true
        }
        if let id = myBattle, rooms[id]?.battle.founder == from, text.contains(" State: ") {
            // The !status answer: "... Bots: BARb1 (hard, team 2), ... Boss: kestrel. State: lobby"
            if let m = text.firstMatch(of: #/Boss: (\S+?)\. State:/#) {
                rooms[id]?.battle.bosses = m.1 == "none" ? [] : [String(m.1)]
            }
            for m in text.matches(of: #/(\S+) \((easy|medium|hard|hard_aggressive), team \d+\)/#) {
                setProfile(String(m.1), String(m.2), in: id)
            }
            changed(id)
            return true
        }
        return false
    }

    /// A room bot's list line: boss, bots, PvE AI, unit cap, counts, start time.
    private func roomLine(from: String, _ text: String) {
        guard text.hasPrefix("ROOM "), let data = text.dropFirst(5).data(using: .utf8),
              let info = try? JSONDecoder().decode(RoomInfo.self, from: data),
              rooms[info.id]?.battle.founder == from else { return }
        rooms[info.id]!.info = info
        rooms[info.id]!.battle.bosses = info.boss
        rooms[info.id]!.battle.vote = info.vote.map {
            RoomVote(command: $0.cmd, by: $0.by, yes: $0.yes, no: $0.no, need: $0.need,
                     ends: Date(timeIntervalSince1970: $0.ends))
        }
        rooms[info.id]!.battle.startedAt = info.started.map { Date(timeIntervalSince1970: $0) }
        if let pw = info.password { rooms[info.id]!.battle.passworded = pw }
        changed(info.id)
    }

    /// BAR: `s.battle.teams <base64 JSON {lobbyId: {teamSize, nbTeams}}>`, unpadded.
    private func battleTeams(_ data: String) {
        var b64 = data.trimmingCharacters(in: .whitespaces)
        while b64.count % 4 != 0 { b64 += "=" }
        guard let raw = Data(base64Encoded: b64),
              let all = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }
        for (key, value) in all {
            guard let id = Int(key), let t = value as? [String: Any] else { continue }
            teams[id] = Teams(size: Self.teamCount(t["teamSize"]), count: Self.teamCount(t["nbTeams"]))
            applyTeams(id)
            changed(id)
        }
    }

    /// BAR: SPADS's `BarManager|{"BattleStateChanged": {...}}` in our room: boss (names
    /// joined by commas, empty for none), locked, teamSize, nbTeams.
    private func barManager(_ json: String, in id: BattleID) {
        guard let raw = json.data(using: .utf8),
              let all = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }
        // The open vote: on start, after each `!vote` and when anyone joins; then its end.
        for key in ["onVoteStart", "currentVote"] {
            if let v = all[key] as? [String: Any] { spadsVote(v, in: id) }
        }
        if all["onVoteStop"] != nil {
            rooms[id]?.battle.vote = nil
            changed(id)
        }
        guard let st = all["BattleStateChanged"] as? [String: Any] else { return }
        if let boss = st["boss"] as? String {
            rooms[id]?.battle.bosses = boss.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        if let locked = st["locked"] as? String { rooms[id]?.battle.locked = locked == "locked" }
        let size = Self.teamCount(st["teamSize"]), count = Self.teamCount(st["nbTeams"])
        if size != nil || count != nil {
            var t = teams[id] ?? Teams()
            if let size { t.size = size }
            if let count { t.count = count }
            teams[id] = t
            applyTeams(id)
        }
        changed(id)
    }

    /// BAR: what SPADS says in our room (without its `* `): votes and boss changes.
    private func spadsSaid(_ text: String, in id: BattleID) {
        if let m = text.wholeMatch(of: #/(\S+) called a vote for command "(.*)" \[!vote y, !vote n, !vote b\]/#) {
            let command = String(m.2), by = String(m.1)
            // BarManager's onVoteStart may have come first, with who voted.
            if rooms[id]?.battle.vote?.command != command {
                let need = estimatedNeed(in: id)
                rooms[id]?.battle.vote = RoomVote(command: command, by: by, yes: [by], no: [], need: need,
                                                  ends: Date().addingTimeInterval(Self.voteTime(command)))
                voteNeedKnown = false
            }
            hub.send(.voteStarted(command: command, by: by))
        } else if let m = text.firstMatch(of: #/^Vote in progress: "(.*)" \[y:(\d+)\/(\d+)(?:\(\d+\))?, n:(\d+)\/(\d+)(?:\(\d+\))?\] \((\d+)s remaining\)/#) {
            var v = rooms[id]?.battle.vote ?? RoomVote(command: String(m.1), by: "", yes: [], no: [], need: 1, ends: Date())
            v.need = Int(m.3) ?? v.need
            v.ends = Date().addingTimeInterval(Double(m.6) ?? 0)
            rooms[id]?.battle.vote = v
            voteNeedKnown = true
        } else if text.hasPrefix("Vote for command ") || text.hasPrefix("Vote cancelled") || text.hasPrefix("Cancelling \"") {
            rooms[id]?.battle.vote = nil
        } else if let m = text.wholeMatch(of: #/Boss mode enabled for (\S+)(?: \(by .*\))?/#) {
            if rooms[id]?.battle.bosses.contains(String(m.1)) == false { rooms[id]?.battle.bosses.append(String(m.1)) }
        } else if text.hasPrefix("Boss mode disabled by ") {
            rooms[id]?.battle.bosses = []
        } else if text.hasPrefix("A game is in progress since "), rooms[id]?.battle.inGame == true,
                  rooms[id]?.battle.startedAt == nil, let age = Self.spadsAge(text) {
            // SPADS's welcome to a room whose game runs: the one place BAR says how long a
            // game that was running at sign in has run.
            rooms[id]?.battle.startedAt = Date().addingTimeInterval(-age)
        } else {
            return
        }
        changed(id)
    }

    /// Seconds in SPADS's game age ("1 hour, 2 minutes and 5 seconds", its secToTime), in
    /// "A game is in progress since <age>."; nil when it says no age ("unknown").
    static func spadsAge(_ text: String) -> TimeInterval? {
        let unit: [String: Double] = ["year": 31_536_000, "day": 86_400, "hour": 3_600, "minute": 60, "second": 1]
        var total = 0.0, found = false
        for m in text.matches(of: #/(\d+) (year|day|hour|minute|second)s?\b/#) {
            total += (Double(m.1) ?? 0) * (unit[String(m.2)] ?? 0)
            found = true
        }
        return found ? total : nil
    }

    /// BAR: SPADS's vote as BarManager sends it: command (words), user, manualVoters
    /// (name: yes, no or blank), remainingVoters.
    private func spadsVote(_ v: [String: Any], in id: BattleID) {
        let command = ((v["command"] as? [Any]) ?? []).map { "\($0)" }.joined(separator: " ")
        guard !command.isEmpty else {
            if rooms[id]?.battle.vote != nil { rooms[id]?.battle.vote = nil; changed(id) }
            return
        }
        let manual = v["manualVoters"] as? [String: String] ?? [:]
        let remaining = (v["remainingVoters"] as? [String: Any])?.count ?? 0
        let by = v["user"] as? String ?? ""
        if rooms[id]?.battle.vote == nil { voteNeedKnown = false }
        var vote = rooms[id]?.battle.vote
            ?? RoomVote(command: command, by: by, yes: [], no: [], need: 1, ends: Date().addingTimeInterval(Self.voteTime(command)))
        vote.command = command
        if !by.isEmpty { vote.by = by }
        vote.yes = manual.filter { $0.value == "yes" }.keys.sorted()
        vote.no = manual.filter { $0.value == "no" }.keys.sorted()
        // SPADS's exact figure comes with "Vote in progress"; till then, a majority of voters.
        if !voteNeedKnown { vote.need = (manual.count + remaining) / 2 + 1 }
        rooms[id]?.battle.vote = vote
        changed(id)
    }

    /// A majority of the room's players: SPADS counts players, not spectators.
    private func estimatedNeed(in id: BattleID) -> Int {
        (rooms[id]?.battle.players.count ?? 1) / 2 + 1
    }

    /// SPADS's vote time on BAR: 60 s for `!boss`, else 30 (spads_cluster.conf, commands_default.conf).
    private static func voteTime(_ command: String) -> Double {
        command.hasPrefix("boss ") || command.hasPrefix("unboss") ? 60 : 30
    }

    /// A team size or count, as a number or a string, 1 to 255 (Chobby's bounds).
    private static func teamCount(_ v: Any?) -> Int? {
        let n = (v as? Int) ?? (v as? String).flatMap { Int($0) }
        guard let n, (1...255).contains(n) else { return nil }
        return n
    }

    private func applyTeams(_ id: BattleID) {
        guard let t = teams[id], let size = t.size, let count = t.count, rooms[id] != nil else { return }
        rooms[id]!.battle.maxPlayers = size * count
    }

    private func setProfile(_ bot: String, _ profile: String, in id: BattleID) {
        botProfiles[bot] = profile
        if let i = rooms[id]?.battle.bots.firstIndex(where: { $0.name == bot }) {
            rooms[id]!.battle.bots[i].options["profile"] = profile
            changed(id)
        }
    }

    // MARK: Waiting for answers

    /// Registers a wait before the line that causes it is sent, so an answer that comes
    /// back at once is not missed. `wait` throws on a refusal or when nothing matched in
    /// time (unless silence means success).
    private func expect(timeout: Double? = nil, silenceIsOK: Bool = false,
                        _ match: @escaping (String) -> Match?) -> Pending {
        let p = Pending(match: match)
        p.timeout = timeout ?? options.timeout
        p.silenceIsOK = silenceIsOK
        waiters[p.id] = p
        arm(p)
        return p
    }

    private func arm(_ p: Pending) {
        let wait = p.timeout, id = p.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            await self?.expire(id)
        }
    }

    private func wait(_ p: Pending) async throws -> String {
        if let r = p.result { return try r.get() }
        return try await withCheckedThrowingContinuation { p.continuation = $0 }
    }

    private func expire(_ id: UUID) {
        guard let p = waiters[id] else { return }
        if p.hold { arm(p); return }
        waiters[id] = nil
        p.finish(p.silenceIsOK ? .success("") : .failure(LobbyError.refused("No answer from the lobby")))
    }

    private func settle(_ line: String) {
        for (id, w) in waiters {
            switch w.match(line) {
            case .ok?: waiters[id] = nil; w.finish(.success(line))
            case .fail(let e)?: waiters[id] = nil; w.finish(.failure(e))
            case nil: break
            }
        }
    }

    private func failWaiters(_ e: LobbyError) {
        let all = waiters
        waiters = [:]
        for w in all.values { w.finish(.failure(e)) }
    }

    /// A chat command to the room, sent privately. `ok` matches the room's public answer
    /// (its SAIDBATTLEEX text), `okLine` any other line, `privateOK` a private answer that
    /// is success; any other private answer from the room is the refusal.
    private func roomCommand(_ command: String, founder: String? = nil, ok: ((String) -> Bool)? = nil,
                             okLine: ((String) -> Bool)? = nil, privateOK: ((String) -> Bool)? = nil,
                             timeout: Double? = nil) async throws {
        let host: String
        if let founder { host = founder } else { host = try currentRoom().battle.founder }
        let prefixPublic = "SAIDBATTLEEX \(host) ", prefixPrivate = "SAIDPRIVATE \(host) "
        let done = expect(timeout: timeout) { l in
            if l.hasPrefix(prefixPublic), let ok, ok(String(l.dropFirst(prefixPublic.count))) { return .ok }
            if let okLine, okLine(l) { return .ok }
            if l.hasPrefix(prefixPrivate) {
                let text = String(l.dropFirst(prefixPrivate.count))
                if text.contains(" State: ") || text.contains(" invites you to room ") { return nil }
                if let privateOK, privateOK(text) { return .ok }
                if text.hasPrefix("Only the boss") { return .fail(.notBoss) }
                return .fail(.refused(text))
            }
            return nil
        }
        send("SAYPRIVATE \(host) !\(command)")
        _ = try await wait(done)
    }

    private func forceAndWait(_ command: String, update prefix: String) async throws {
        // SPADS says nothing on success, only the status line.
        if bar { try await spadsCommand(command, okLine: { $0.hasPrefix(prefix) }); return }
        try await roomCommand(command, okLine: { $0.hasPrefix(prefix) })
    }

    /// BAR: `!start`, `!forcestart` or `!cv ...` to SPADS. "Launching game..." is success;
    /// its "not ready" and "unsynced" refusals name who holds the start up.
    private func spadsStart(_ command: String) async throws {
        do {
            try await spadsCommand(command, ok: {
                $0.hasPrefix("Launching game") || $0.hasPrefix("Preparing to launch game") || $0.hasPrefix("Forcing game start")
            }, timeout: 30)
        } catch LobbyError.refused(let why) where why.hasPrefix("Unable to start game, ") {
            let rest = why.dropFirst("Unable to start game, ".count)
            for (state, error) in [("not ready", LobbyError.notReady), ("unsynced", LobbyError.unsynced)] {
                if let m = rest.wholeMatch(of: #/following players are (.+): (.+)/#), m.1 == state {
                    throw error(m.2.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
                }
                if rest.hasSuffix(" is \(state)") { throw error([String(rest.dropLast(" is \(state)".count))]) }
            }
            throw LobbyError.refused(why)
        }
    }

    /// BAR: a command to the room's SPADS autohost (docs/cross-play.md, SPADS replies).
    /// Sent privately, SPADS answers privately; `inBattle` says it in the room's chat, for
    /// what SPADS takes only there (`!boss`, `!unboss`, `!kick`), and it answers there.
    /// What changed is said in the room as `* <text>` either way. `ok` matches SPADS's
    /// text, private or in the room; `okLine` any other line. A vote SPADS opens for it
    /// throws `voteStarted`; any other answer to us is the refusal, in SPADS's words.
    private func spadsCommand(_ command: String, inBattle: Bool = false, ok: ((String) -> Bool)? = nil,
                              okLine: ((String) -> Bool)? = nil, timeout: Double? = nil) async throws {
        let host = try currentRoom().battle.founder
        guard let me = myself?.name else { throw LobbyError.notSignedIn }
        let gap = lastSpads.addingTimeInterval(Self.spadsSpacing).timeIntervalSinceNow
        if gap > 0 { try? await Task.sleep(nanoseconds: UInt64(gap * 1e9)) }
        lastSpads = Date()
        let pub = "SAIDBATTLEEX \(host) * ", priv = "SAIDPRIVATE \(host) "
        let done = expect(timeout: timeout) { l in
            if let okLine, okLine(l) { return .ok }
            let text: String, isPrivate: Bool
            if l.hasPrefix(pub) { text = String(l.dropFirst(pub.count)); isPrivate = false }
            else if l.hasPrefix(priv) { text = String(l.dropFirst(priv.count)); isPrivate = true }
            else { return nil }
            if text.hasPrefix("BarManager|") { return nil }
            if let ok, ok(text) { return .ok }
            if let m = text.wholeMatch(of: #/(\S+) called a vote for command "(.*)" \[!vote y, !vote n, !vote b\]/#), m.1 == me {
                return .fail(.voteStarted(String(m.2)))
            }
            if isPrivate || Self.spadsRefusal(text, me: me) { return .fail(.refused(Self.spadsWords(text, me: me))) }
            return nil
        }
        send(inBattle ? "SAYBATTLE !\(command)" : "SAYPRIVATE \(host) !\(command)")
        _ = try await wait(done)
    }

    /// SPADS's refusals said in the room: to us by name, or its "Unable to ..." family.
    static func spadsRefusal(_ text: String, me: String) -> Bool {
        text.hasPrefix("\(me), ") || ["Unable to ", "Invalid ", "Ambiguous ", "Could not find", "Boss mode already",
                                     "Cannot force", "Nice try"].contains { text.hasPrefix($0) }
    }

    /// SPADS's words without our name in front: "You are not allowed to ...".
    static func spadsWords(_ text: String, me: String) -> String {
        guard text.hasPrefix("\(me), ") else { return text }
        let rest = text.dropFirst(me.count + 2)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    // MARK: Helpers

    private func send(_ line: String) {
        if bar {
            // Well under Teiserver's 200 a minute, which ends the line; past the cap a
            // line is dropped and its wait times out.
            let now = Date()
            sentAt.removeAll { now.timeIntervalSince($0) > 60 }
            guard sentAt.count < Self.barCommandCap else { return }
            sentAt.append(now)
        }
        connection?.send(line)
    }

    private func sendMyStatus() {
        if let id = myBattle, let b = rooms[id]?.battle {
            myStatus.sync = options.hasContent(b.map, b.game) ? .synced : .unsynced
        }
        send("MYBATTLESTATUS \(Self.encode(myStatus)) \(Self.encode(myColour))")
    }

    /// Sends our battle status again when the sync bit has changed: the room's map or game
    /// came onto the phone (or went), so the room sees us synced without waiting for the
    /// next status change.
    public func refreshSync() async { syncChanged() }

    private func syncChanged() {
        guard let id = myBattle, let b = rooms[id]?.battle else { return }
        let want: BattleStatus.Sync = options.hasContent(b.map, b.game) ? .synced : .unsynced
        if want != myStatus.sync { sendMyStatus() }
    }

    private func updateMe(in id: BattleID) {
        if let me = myself { users[me.name]?.battleID = id }
    }

    private func signedIn() throws -> User {
        guard let myself, connection != nil, loginDone else { throw LobbyError.notSignedIn }
        return myself
    }

    private func currentRoom() throws -> Room {
        _ = try signedIn()
        guard let id = myBattle, let r = rooms[id] else { throw LobbyError.notInBattle }
        return r
    }

    /// With no boss anyone may run room commands (bar-room); with one, only the boss.
    private func requireBossOrOpen() throws {
        let b = try currentRoom().battle
        if !b.bosses.isEmpty, let me = myself, !b.bosses.contains(me.id) { throw LobbyError.notBoss }
    }

    private func requireOwnerOrBoss(_ b: Battle, owner: UserID) throws {
        guard let me = myself else { throw LobbyError.notSignedIn }
        if owner == me.id || b.bosses.contains(me.id) || b.bosses.isEmpty { return }
        throw LobbyError.notBoss
    }

    private func emptiestAllyTeam(_ b: Battle, except me: UserID) -> Int {
        let players = b.players.filter { $0.id != me }
        func count(_ a: Int) -> Int {
            players.filter { $0.status.allyTeam == a }.count + b.bots.filter { $0.status.allyTeam == a }.count
        }
        return count(1) < count(0) ? 1 : 0
    }

    private func freeColour(_ b: Battle) -> TeamColour {
        let used = (b.users.filter { $0.id != myself?.id }.map(\.colour) + b.bots.map(\.colour)).map(Self.encode)
        return LocalLobby.colours.first { !used.contains(Self.encode($0)) } ?? LocalLobby.colours[0]
    }

    private func peopleList() -> [User] {
        var out = users.values.filter { !$0.isBot && $0.name != "ChanServ" }
        for f in friendList.values where users[f.user.name] == nil {
            var u = f.user
            u.online = false
            out.append(u)
        }
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private func peopleChanged() {
        if loginDone { hub.send(.people(peopleList())) }
    }

    private func friendsSorted() -> [Friend] {
        friendList.values.map { f in
            var f = f
            if let u = users[f.user.name] { f.user = u } else { f.user.online = false }
            return f
        }.sorted { $0.user.name < $1.user.name }
    }

    private func summaries() -> [BattleSummary] {
        rooms.values.filter { runsHere($0.battle) || $0.battle.id == myBattle }
            .sorted { $0.battle.id < $1.battle.id }.map { r in
            let b = r.battle
            // The room we are in: from what we hold. Others: from the room's list line.
            if b.id == myBattle {
                var s = BattleSummary(b, founderName: b.founder, userName: { $0 })
                s.teamSize = teams[b.id]?.size
                s.teamCount = teams[b.id]?.count
                return s
            }
            if bar { return barSummary(r) }
            let people = b.users.count
            guard let i = r.info else {
                let specs = min(people, r.spectatorCount)
                return BattleSummary(id: b.id, title: b.title, founderName: b.founder, map: b.map, game: b.game,
                                     players: people - specs, maxPlayers: b.maxPlayers, spectators: specs,
                                     passworded: b.passworded, locked: b.locked, inGame: b.inGame)
            }
            return BattleSummary(id: b.id, title: b.title, founderName: b.founder, map: b.map, game: b.game,
                                 players: i.players + i.bots + (i.pve == nil ? 0 : 1), maxPlayers: b.maxPlayers,
                                 spectators: i.specs, passworded: b.passworded, locked: b.locked, inGame: b.inGame,
                                 bosses: i.boss, ranked: i.ranked, unitCap: i.maxunits, pveAI: i.pve, bots: i.bots,
                                 startedAt: b.startedAt)
        }
    }

    /// BAR, a room we are not in. The founder (SPADS) counts as a member and a spectator,
    /// as Chobby counts. Players only when the server sends who is in other rooms.
    private func barSummary(_ r: Room) -> BattleSummary {
        let b = r.battle
        let players = seesAllMembers ? max(0, b.users.count + 1 - r.spectatorCount) : 0
        return BattleSummary(id: b.id, title: b.title, founderName: b.founder, map: b.map, game: b.game,
                             players: players, maxPlayers: b.maxPlayers, spectators: max(0, r.spectatorCount - 1),
                             passworded: b.passworded, locked: b.locked, inGame: b.inGame, startedAt: b.startedAt,
                             playersKnown: seesAllMembers, teamSize: teams[b.id]?.size, teamCount: teams[b.id]?.count,
                             touchBlock: b.touchBlock)
    }

    /// What the server sent beyond the summaries, for the live test against BAR.
    struct Diagnostics {
        var users: Int
        var bots: Int
        var engines: [BattleID: String]
        /// Rooms whose max players came from `s.battle.teams` or BarManager.
        var teamsKnown: Set<BattleID>
        var unhandled: [String: Int]
    }

    func diagnostics() -> Diagnostics {
        Diagnostics(users: users.count, bots: users.values.filter(\.isBot).count,
                    engines: rooms.mapValues(\.battle.engine),
                    teamsKnown: Set(teams.filter { rooms[$0.key] != nil && $0.value.size != nil && $0.value.count != nil }.keys), unhandled: unhandled)
    }

    private func changed(_ id: BattleID) {
        guard loginDone else { return }
        if id == myBattle, let b = rooms[id]?.battle { hub.send(.battle(b)) }
        hub.send(.battles(summaries()))
    }

    private func post(_ m: ChatMessage) {
        chat[m.target, default: []].append(m)
        if chat[m.target]!.count > 500 { chat[m.target]!.removeFirst(100) }
        hub.send(.chat(m))
    }

    private func system(_ text: String, in battle: BattleID) {
        let founder = rooms[battle].map { users[$0.battle.founder] ?? User(id: $0.battle.founder, name: $0.battle.founder) }
            ?? User(id: "lobby", name: "lobby", isBot: true)
        post(ChatMessage(id: nextID("m"), target: .battle(battle), from: founder, text: text, at: Date(),
                         isAction: false, isSystem: true))
    }

    private func nextID(_ prefix: String) -> String {
        counter += 1
        return "\(prefix)-\(counter)"
    }

    // MARK: Protocol pieces (internal for tests)

    static func split(_ s: String) -> (String, String) {
        guard let i = s.firstIndex(of: " ") else { return (s, "") }
        return (String(s[..<i]), String(s[s.index(after: i)...]))
    }

    static func tag(_ s: String, _ key: String) -> String? {
        for t in s.split(separator: "\t") {
            let kv = t.split(separator: "=", maxSplits: 1)
            if kv.count == 2, kv[0] == key { return String(kv[1]) }
        }
        return nil
    }

    /// Battle status bits (docs/lobby-protocol.md, Battle status).
    static func encode(_ s: BattleStatus) -> Int {
        let sync = s.sync == .synced ? 1 : s.sync == .unsynced ? 2 : 0
        return (s.ready ? 2 : 0) | (s.team & 15) << 2 | (s.allyTeam & 15) << 6 | (s.isPlayer ? 1024 : 0)
            | (min(100, max(0, s.handicap)) & 127) << 11 | sync << 22 | (s.side & 15) << 24
    }

    static func decode(_ v: Int) -> BattleStatus {
        let sync: BattleStatus.Sync = [1: .synced, 2: .unsynced][(v >> 22) & 3] ?? .unknown
        return BattleStatus(ready: v & 2 != 0, team: (v >> 2) & 15, allyTeam: (v >> 6) & 15, isPlayer: v & 1024 != 0,
                            handicap: (v >> 11) & 127, sync: sync, side: (v >> 24) & 15)
    }

    /// 0xBBGGRR as a decimal integer.
    static func encode(_ c: TeamColour) -> Int {
        func b(_ v: Double) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return b(c.r) | b(c.g) << 8 | b(c.b) << 16
    }

    static func decodeColour(_ v: Int) -> TeamColour {
        TeamColour(Double(v & 255) / 255, Double((v >> 8) & 255) / 255, Double((v >> 16) & 255) / 255)
    }

    /// The protocol's password field: base64 of the MD5. Our lobby ignores it.
    static func hash(_ password: String) -> String {
        #if canImport(CryptoKit)
        return Data(Insecure.MD5.hash(data: Data(password.utf8))).base64EncodedString()
        #else
        return "1B2M2Y8AsgTpgAmY7PhCfg=="
        #endif
    }

    static func newScriptPassword() -> String {
        String(UInt32.random(in: 100_000_000...UInt32.max))
    }
}
