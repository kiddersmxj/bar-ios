import Foundation
import Network
import XCTest
@testable import BarLobby

/// A lobby on loopback that answers the way uberserver and the room bot did in a test
/// run on 2026-11-30 (docs/lobby.md). Room 1 (founder barhost, pcfriend in it)
/// and room 2 (founder barhost2, empty).
final class FakeLobby: @unchecked Sendable {
    let listener: NWListener
    let queue = DispatchQueue(label: "fake-lobby")
    private(set) var received: [String] = []
    private var clients: [NWConnection] = []
    private var name = ""
    private var map = "Red Comet Remake 1.8 Mobile"
    private var roomID = 1
    /// !start answers "Not ready" while this is set.
    var readyRefusal = false
    private var founder: String { roomID == 1 ? "barhost" : "barhost2" }
    var port: Int { Int(listener.port?.rawValue ?? 0) }

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] c in self?.accept(c) }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
    }

    func lines() -> [String] { queue.sync { received } }

    /// Drops every client, as a lobby restart would.
    func dropAll() { queue.sync { clients.forEach { $0.cancel() }; clients = [] } }

    /// As the lobby does when another device of the login signs in with the name.
    func signedInElsewhere(_ device: String) {
        queue.sync {
            for c in clients { sendAndClose(c, "SERVERMSG Signed in on \(device)") }
            clients = []
        }
    }

    /// Sends lines to every client, as the lobby does when others come and go.
    func push(_ lines: String...) {
        queue.sync { for c in clients { for l in lines { send(c, l) } } }
    }

    private func accept(_ c: NWConnection) {
        clients.append(c)
        c.start(queue: queue)
        send(c, "TASSERVER 0.38-33-ga5f3b28 * 8201 0")
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self else { return }
            var buf = buffer + (data ?? Data())
            while let nl = buf.firstIndex(of: 0x0A) {
                let line = String(decoding: buf[buf.startIndex..<nl], as: UTF8.self)
                buf.removeSubrange(buf.startIndex...nl)
                self.received.append(line)
                self.answer(c, line)
            }
            if !done && err == nil { self.read(c, buf) }
        }
    }

    private func send(_ c: NWConnection, _ lines: String...) {
        for l in lines { c.send(content: Data((l + "\n").utf8), completion: .idempotent) }
    }

    /// As twisted's loseConnection: the line goes out, then the connection closes.
    private func sendAndClose(_ c: NWConnection, _ line: String) {
        c.send(content: Data((line + "\n").utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    private func answer(_ c: NWConnection, _ line: String) {
        let w = line.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = w.count > 1 ? w[1] : ""
        switch w[0] {
        case "PING": send(c, "PONG")
        case "LOGIN":
            name = String(rest.split(separator: " ")[0])
            send(c, "ACCEPTED \(name)", "MOTD Welcome", "ADDUSER barhost ?? 1 room-bot 0.1", "ADDUSER \(name) ?? 2 BAR-iOS 1.0",
                 "ADDUSER pcfriend ?? 3 Chobby",
                 "BATTLEOPENED 1 0 0 barhost game.example.invalid 8452 16 0 0 12345 spring\t2026.09.03\t\(map)\tBAR on an own server\tBAR Mobile 0.18",
                 "UPDATEBATTLEINFO 1 0 0 12345 \(map)", "JOINEDBATTLE 1 pcfriend", "CLIENTSTATUS barhost 64",
                 "ADDUSER barhost2 ?? 4 room-bot 0.1",
                 "BATTLEOPENED 2 0 0 barhost2 game.example.invalid 8452 16 0 0 12345 spring\t2026.09.03\t\(map)\tRoom two\tBAR Mobile 0.18",
                 "CLIENTSTATUS barhost2 64", "LOGININFOEND")
        case "JOINBATTLE":
            let w = rest.split(separator: " ").map(String.init)
            roomID = Int(w[0]) ?? 1
            let pw = w.last ?? ""
            send(c, "JOINBATTLE \(roomID) 12345", "JOINEDBATTLE \(roomID) \(name) \(pw)",
                 "SETSCRIPTTAGS game/startpostype=2\tgame/modoptions/maxunits=500")
            if roomID == 1 { send(c, "CLIENTBATTLESTATUS pcfriend \(1024 | 1 << 22 | 1 << 6) 255") }
            send(c, "ADDSTARTRECT 0 0 0 50 200", "ADDSTARTRECT 1 150 0 200 200", "REQUESTBATTLESTATUS")
        case "MYBATTLESTATUS":
            let p = rest.split(separator: " ")
            send(c, "CLIENTBATTLESTATUS \(name) \(p[0]) \(p[1])")
        case "ADDBOT":
            let p = rest.split(separator: " ")
            send(c, "ADDBOT \(roomID) \(p[0]) \(name) \(p[1]) \(p[2]) \(p[3])")
        case "REMOVEBOT": send(c, "REMOVEBOT \(roomID) \(rest)")
        case "SAYBATTLE":
            send(c, "SAIDBATTLE \(name) \(rest)")
            if rest == "!rejoinme" { room(c, rest) }
        case "SAYPRIVATE":
            let (to, text) = SpringLobby.split(rest)
            send(c, "SAYPRIVATE \(to) \(text)")
            if to == founder { room(c, text) }
        case "LEAVEBATTLE": send(c, "LEFTBATTLE \(roomID) \(name)")
        case "FRIENDLIST": send(c, "FRIENDLISTBEGIN", "FRIENDLIST userName=pcfriend", "FRIENDLISTEND")
        case "FRIENDREQUESTLIST": send(c, "FRIENDREQUESTLISTBEGIN", "FRIENDREQUESTLIST userName=newbie", "FRIENDREQUESTLISTEND")
        case "FRIENDREQUEST":
            if rest.contains("nobody") { send(c, "SERVERMSG No such user.") }
        case "JOIN":
            send(c, "JOIN \(rest)", "CLIENTS \(rest) \(name)")
            if rest == "bar_rooms" {
                // The room bot says its list line again for whoever joins.
                send(c, "SAID bar_rooms barhost ROOM {\"boss\":[\"pcfriend\"],\"bots\":1,\"id\":1,\"maxunits\":500,"
                     + "\"players\":1,\"pve\":\"RaptorsAI\",\"ranked\":false,\"specs\":0,\"started\":1764500000}")
            }
        case "SAY":
            let (ch, text) = SpringLobby.split(rest)
            send(c, "SAID \(ch) \(name) \(text)")
        case "RENAMEACCOUNT":
            if rest == "pcfriend" { send(c, "SERVERMSG Failed to rename to <pcfriend>: Username already exists."); break }
            sendAndClose(c, "SERVERMSG Your account has been renamed to <\(rest)>. Reconnect with the new username (you will now be automatically disconnected).")
        default: break
        }
    }

    /// The room bot's answers.
    private func room(_ c: NWConnection, _ text: String) {
        let words = text.dropFirst().split(separator: " ").map(String.init)
        switch words.first {
        case "status":
            send(c, "SAIDPRIVATE \(founder) BAR Mobile 0.18 on \(map). Players: \(name). Spectators: none. Bots: none. Options: defaults. Boss: none. State: lobby")
        case "password":
            send(c, "SAIDBATTLEEX \(founder) " + (words.count > 1 ? "The room has a password now" : "The room is open: no password"))
        case "boss":
            send(c, "SAIDBATTLEEX \(founder) \(words.count > 1 ? words[1] : name) is now boss")
        case "unboss":
            send(c, "SAIDBATTLEEX \(founder) No boss: anyone can set the room up")
        case "map":
            let want = words.dropFirst().joined(separator: " ")
            if want.contains("Nowhere") {
                send(c, "SAIDPRIVATE \(founder) No single map matches '\(want)'. Maps: \(map)")
            } else {
                map = want
                send(c, "UPDATEBATTLEINFO \(roomID) 0 0 999 \(map)", "REMOVESTARTRECT 0", "SAIDBATTLEEX \(founder) Map is now \(map)")
            }
        case "bset":
            send(c, "SETSCRIPTTAGS game/startpostype=2\tgame/modoptions/\(words[1])=\(words[2])",
                 "SAIDBATTLEEX \(founder) \(words[1]) = \(words[2])")
        case "aiProfile":
            let p = words.last!.contains("easy") ? "easy" : "hard"
            send(c, "SAIDBATTLEEX \(founder) \(words[1]) plays \(p)")
        case "addbox":
            send(c, "ADDSTARTRECT \(Int(words[5])! - 1) \(words[1]) \(words[2]) \(words[3]) \(words[4])",
                 "SAIDBATTLEEX \(founder) Start box for team \(words[5]) set")
        case "start" where readyRefusal:
            send(c, "SAIDPRIVATE \(founder) Not ready: pcfriend, juno. !forcestart starts anyway")
        case "start", "forcestart":
            send(c, "SAIDBATTLEEX \(founder) Starting \(map): the host is loading it")
            queue.asyncAfter(deadline: .now() + 0.3) { self.send(c, "CLIENTSTATUS \(self.founder) 65") }
        case "cv":
            send(c, "SAIDBATTLEEX \(founder) \(name) called a vote to start: !vote y or !vote n (1 of 2 yes needed, 60 s)",
                 "SAID bar_rooms \(founder) ROOM {\"boss\":[\"pcfriend\"],\"bots\":0,\"id\":\(roomID),\"players\":2,\"pve\":null,"
                 + "\"ranked\":false,\"specs\":0,\"started\":null,\"vote\":{\"by\":\"\(name)\",\"cmd\":\"\(words[1])\","
                 + "\"ends\":1764500060,\"need\":2,\"no\":[],\"yes\":[\"\(name)\"]}}")
        case "rejoinme":
            send(c, "CLIENTSTATUS \(founder) 65")
        case "vote":
            send(c, "SAIDBATTLEEX \(founder) \(name) votes yes (1 of 2 yes needed)",
                 "SAIDBATTLEEX \(founder) Vote passed: start")
        case "invite":
            send(c, "SAIDPRIVATE \(founder) Invited \(words[1]): a push to 1 phone")
            // As if someone else invited us back.
            send(c, "SAIDPRIVATE \(founder) pcfriend invites you to room 1: BAR on an own server")
        default:
            send(c, "SAIDPRIVATE \(founder) Unknown command")
        }
    }
}

final class SpringLobbyTests: XCTestCase {
    func testStatusBits() {
        let s = BattleStatus(ready: true, team: 3, allyTeam: 1, isPlayer: true, handicap: 20, sync: .synced, side: 1)
        let v = SpringLobby.encode(s)
        // As that run's status(1, 1) with team 3 and bonus 20.
        XCTAssertEqual(v, 2 | 3 << 2 | 1 << 6 | 1024 | 20 << 11 | 1 << 22 | 1 << 24)
        XCTAssertEqual(SpringLobby.decode(v), s)
        XCTAssertEqual(SpringLobby.encode(SpringLobby.decodeColour(16737792)), 16737792)
        XCTAssertEqual(SpringLobby.hash(""), "1B2M2Y8AsgTpgAmY7PhCfg==")
        XCTAssertEqual(SpringLobby.tag("userName=sable\tmsg=hi", "msg"), "hi")
    }

    func fake() throws -> (FakeLobby, SpringLobby) {
        let f = try FakeLobby()
        var o = SpringLobby.Options()
        o.host = "127.0.0.1"
        o.port = f.port
        o.timeout = 3
        return (f, SpringLobby(options: o))
    }

    /// Collects events in the background.
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [LobbyEvent] = []
        init(_ s: AsyncStream<LobbyEvent>) { Task { for await e in s { self.add(e) } } }
        private func add(_ e: LobbyEvent) { lock.lock(); events.append(e); lock.unlock() }
        var all: [LobbyEvent] { lock.lock(); defer { lock.unlock() }; return events }
        func wait(_ seconds: Double = 5, _ match: (LobbyEvent) -> Bool) async -> LobbyEvent? {
            let end = Date().addingTimeInterval(seconds)
            while Date() < end {
                if let e = all.first(where: match) { return e }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            return nil
        }
    }

    /// The room bot reconnecting (the room bot restarted) is still a bot, not a person online.
    func testBotThatComesBackIsNotAPerson() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "tester", password: "")
        _ = await log.wait { if case .people = $0 { return true }; return false }
        f.push("REMOVEUSER barhost", "ADDUSER barhost ?? 1 room-bot 0.1", "CLIENTSTATUS barhost 64")
        _ = await log.wait { if case .people(let p) = $0 { return p.contains { $0.name == "barhost" } }; return false }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        let last = log.all.compactMap { e -> [User]? in if case .people(let p) = e { return p }; return nil }.last
        XCTAssertEqual(last?.filter(\.online).map(\.name), ["pcfriend", "tester"])
    }

    func testAgainstFakeRoom() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        let me = try await l.signIn(name: "tester", password: "")
        XCTAssertEqual(me.name, "tester")
        // The room list line: boss, unit cap, PvE AI, bots and start time for a room we are not in.
        let line = await log.wait { if case .battles(let s) = $0 { return s.first?.pveAI != nil }; return false }
        guard case .battles(let list)? = line else { return XCTFail("no room list line") }
        XCTAssertEqual(list.map(\.founderName), ["barhost", "barhost2"])
        XCTAssertEqual(list.first?.players, 3)
        XCTAssertEqual(list.first?.bosses, ["pcfriend"])
        XCTAssertEqual(list.first?.unitCap, 500)
        XCTAssertEqual(list.first?.pveAI, "RaptorsAI")
        XCTAssertEqual(list.first?.bots, 1)
        XCTAssertEqual(list.first?.ranked, false)
        XCTAssertEqual(list.first?.startedAt, Date(timeIntervalSince1970: 1764500000))
        XCTAssertTrue(f.lines().contains("JOIN bar_rooms"))
        let channels = try await l.history(.channel("bar_rooms"))
        XCTAssertTrue(channels.isEmpty, "the list line is not chat")
        let people = try await l.people()
        XCTAssertEqual(people.filter(\.online).map(\.name), ["pcfriend", "tester"])
        XCTAssertEqual(people.first { $0.name == "pcfriend" }?.isPC, true)

        var b = try await l.joinBattle(1, password: nil)
        XCTAssertEqual(b.map, "Red Comet Remake 1.8 Mobile")
        XCTAssertEqual(b.modOptions, ["maxunits": "500"])
        XCTAssertEqual(b.startBoxes[1], StartBox(left: 0.75, top: 0, right: 1, bottom: 1))
        XCTAssertEqual(b.user("pcfriend")?.status.allyTeam, 1)
        // pcfriend is on ally 1, so we go on 0.
        _ = await log.wait { _ in f.lines().contains { $0.hasPrefix("MYBATTLESTATUS") } }
        let sent = try XCTUnwrap(f.lines().first { $0.hasPrefix("MYBATTLESTATUS") })
        XCTAssertEqual(SpringLobby.decode(Int(sent.split(separator: " ")[1])!).allyTeam, 0)
        XCTAssertTrue(f.lines().contains { $0.hasPrefix("JOINBATTLE 1 empty ") })

        // Room 1 has pcfriend in it, so hosting takes the empty room 2, private.
        b = try await l.hostBattle(title: "x", password: "roompass1")
        XCTAssertEqual(b.id, 2)
        XCTAssertEqual(b.bosses, ["tester"])
        XCTAssertTrue(f.lines().contains("SAYPRIVATE barhost2 !password roompass1"))
        XCTAssertTrue(f.lines().contains { $0.hasPrefix("JOINBATTLE 2 empty ") })
        try await l.setMap("Quicksilver Remake 1.24 Mobile")
        do { try await l.setMap("Nowhere"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("No single map matches 'Nowhere'. Maps: Quicksilver Remake 1.24 Mobile"))
        }
        try await l.setModOptions(["deathmode": "com"])
        try await l.setStartBox(StartBox(left: 0, top: 0, right: 0.5, bottom: 0.5), allyTeam: 1)
        let bot = try await l.addBot(shortName: "BARb", version: "stable", options: ["profile": "easy"],
                                     status: BattleStatus(allyTeam: 1, side: 1))
        XCTAssertEqual(bot.name, "BARb1")
        XCTAssertTrue(f.lines().contains { $0.hasPrefix("ADDBOT BARb1 ") && $0.hasSuffix(" BARb|stable") })
        XCTAssertTrue(f.lines().contains("SAYPRIVATE barhost2 !aiProfile BARb1 {\"profile\":\"easy\"}"))
        _ = await log.wait { if case .battle(let b) = $0 { return b.bots.first?.options["profile"] == "easy" }; return false }

        try await l.say("gl hf", to: .battle(2))
        let chat = await log.wait { if case .chat(let m) = $0 { return m.text == "gl hf" }; return false }
        XCTAssertNotNil(chat)

        try await l.invite("pcfriend", to: .battle(2))
        let inv = await log.wait { if case .invite = $0 { return true }; return false }
        guard case .invite(let invite)? = inv else { return XCTFail("no invite") }
        XCTAssertEqual(invite.from.name, "pcfriend")
        XCTAssertEqual(invite.target, .battle(1))

        try await l.setBoss(nil)
        _ = await log.wait { if case .battle(let b) = $0 { return b.bosses.isEmpty }; return false }
        try await l.setBoss("tester")
        f.readyRefusal = true
        do { try await l.start(); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .notReady(["pcfriend", "juno"])) }
        f.readyRefusal = false
        try await l.forceStart()
        XCTAssertTrue(f.lines().contains("SAYPRIVATE barhost2 !forcestart"))
        let go = await log.wait { if case .gameStarting = $0 { return true }; return false }
        guard case .gameStarting(let launch)? = go else { return XCTFail("no gameStarting") }
        XCTAssertEqual(launch.host, "game.example.invalid")
        XCTAssertEqual(launch.port, 8452)
        XCTAssertEqual(launch.playerName, "tester")
        let joinLine = f.lines().last { $0.hasPrefix("JOINBATTLE ") }!
        XCTAssertEqual(launch.scriptPassword, String(joinLine.split(separator: " ").last!))
        XCTAssertFalse(launch.spectator)

        let friends = try await l.friends()
        XCTAssertEqual(friends.map(\.status), [.requestReceived, .friend])
        do { try await l.addFriend(name: "nobody"); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .noSuchUser) }
        try await l.joinChannel("main")
        try await l.say("hello", to: .channel("main"))
        _ = await log.wait { if case .chat(let m) = $0 { return m.target == .channel("main") }; return false }
        let main = try await l.history(.channel("main"))
        XCTAssertEqual(main.map(\.text), ["hello"])

        try await l.leaveBattle()
        await l.signOut()
    }

    /// A player who is not boss: !cv start opens a vote the room list line carries; a
    /// passed vote clears it.
    func testStartVote() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "phoneuser", password: "")
        _ = try await l.joinBattle(1, password: nil)
        try await l.callStartVote(force: false)
        XCTAssertTrue(f.lines().contains("SAYPRIVATE barhost !cv start"))
        let open = await log.wait { if case .battle(let b) = $0 { return b.vote != nil }; return false }
        guard case .battle(let b)? = open, let v = b.vote else { return XCTFail("no vote") }
        XCTAssertEqual(v, RoomVote(command: "start", by: "phoneuser", yes: ["phoneuser"], no: [], need: 2,
                                   ends: Date(timeIntervalSince1970: 1764500060)))
        XCTAssertEqual(b.bosses, ["pcfriend"])
        try await l.vote(true)
        XCTAssertTrue(f.lines().contains("SAYPRIVATE barhost !vote y"))
        _ = await log.wait { if case .battle(let b) = $0 { return b.vote == nil }; return false }

        // The room's game runs: Rejoin connects with this join's script password, as
        // Chobby does (the room adds it to the game with /adduser).
        try await l.say("!rejoinme", to: .battle(1))
        _ = await log.wait { if case .gameStarting = $0 { return true }; return false }
        try await l.rejoinGame()
        let joinLine = f.lines().last { $0.hasPrefix("JOINBATTLE ") }!
        let pw = String(joinLine.split(separator: " ").last!)
        let go = await log.wait { e in
            if case .gameStarting(let g) = e { return g.scriptPassword == pw }; return false
        }
        XCTAssertNotNil(go)
        await l.signOut()
    }

    func testSignedInElsewhereStopsReconnecting() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "tester", password: "")
        f.signedInElsewhere("iphone-4")
        let e = await log.wait { if case .signedInElsewhere = $0 { return true }; return false }
        guard case .signedInElsewhere(let device)? = e else { return XCTFail("no signedInElsewhere") }
        XCTAssertEqual(device, "iphone-4")
        // No sign-in again by itself.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        XCTAssertEqual(f.lines().filter { $0.hasPrefix("LOGIN ") }.count, 1)
        // Sign in here takes it back.
        _ = try await l.signIn(name: "tester", password: "")
        XCTAssertEqual(f.lines().filter { $0.hasPrefix("LOGIN ") }.count, 2)
        await l.signOut()
    }

    func testRename() async throws {
        let (f, l) = try fake()
        _ = try await l.signIn(name: "tester", password: "")
        do { _ = try await l.rename(to: "pcfriend"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("The name 'pcfriend' is taken"))
        }
        do { _ = try await l.rename(to: "x-y"); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .badName) }
        let u = try await l.rename(to: "tester_new")
        XCTAssertEqual(u.name, "tester_new")
        XCTAssertEqual(f.lines().filter { $0.hasPrefix("LOGIN ") }.map { $0.split(separator: " ")[1] }, ["tester", "tester_new"])
        await l.signOut()
    }

    func testNameRule() {
        XCTAssertTrue(LocalLobby.validName("tester"))
        XCTAssertTrue(LocalLobby.validName("[ABC]player_2"))
        XCTAssertFalse(LocalLobby.validName("mx"))
        XCTAssertFalse(LocalLobby.validName("player-k"))
        XCTAssertFalse(LocalLobby.validName(String(repeating: "a", count: 21)))
    }

    func testReconnects() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "tester", password: "")
        _ = try await l.joinBattle(1, password: nil)
        try await l.joinChannel("main")
        f.dropAll()
        let off = await log.wait { if case .connection(.offline) = $0 { return true }; return false }
        XCTAssertNotNil(off)
        let back = await log.wait(10) { e in
            if case .connection(.online) = e { return log.all.filter { if case .connection(.online) = $0 { return true }; return false }.count >= 2 }
            return false
        }
        XCTAssertNotNil(back)
        // Rejoined the battle and the channel.
        _ = await log.wait { _ in f.lines().filter { $0.hasPrefix("JOINBATTLE") }.count >= 2 }
        XCTAssertEqual(f.lines().filter { $0.hasPrefix("JOINBATTLE") }.count, 2)
        XCTAssertEqual(f.lines().filter { $0 == "JOIN main" }.count, 2)
        await l.signOut()
    }
}

/// Against a running own lobby. BAR_LOBBY_LIVE=1, BAR_LOBBY_HOST and BAR_LOBBY_PORT (as in
/// local.conf), and BAR_LOBBY_NAME (default tester): a name this machine may sign in as. BAR_LOBBY_START=1 also starts a
/// game on the host and stops it again. BAR_LOBBY_SECOND=<name> (a second name of the same
/// login) runs the invite and private chat between two clients.
final class SpringLobbyLiveTests: XCTestCase {
    var env: [String: String] { ProcessInfo.processInfo.environment }

    func live(_ name: String? = nil) throws -> (SpringLobby, String) {
        try XCTSkipUnless(env["BAR_LOBBY_LIVE"] == "1" && !(env["BAR_LOBBY_HOST"] ?? "").isEmpty,
                          "BAR_LOBBY_LIVE=1 and BAR_LOBBY_HOST run against the lobby")
        return (lobby(), name ?? env["BAR_LOBBY_NAME"] ?? "tester")
    }

    func lobby() -> SpringLobby {
        var o = SpringLobby.Options()
        if let h = env["BAR_LOBBY_HOST"] { o.host = h }
        if let p = env["BAR_LOBBY_PORT"].flatMap(Int.init) { o.port = p }
        return SpringLobby(options: o)
    }

    func testRoomLikeLobbyTry() async throws {
        let (l, name) = try live()
        let log = SpringLobbyTests.Log(l.events())
        _ = try await l.signIn(name: name, password: "")
        let list = try await l.battles()
        let room = try XCTUnwrap(list.first { $0.founderName.hasPrefix("barhost") })
        var b = try await l.joinBattle(room.id, password: nil)
        XCTAssertEqual(b.founder, room.founderName)
        XCTAssertFalse(b.startBoxes.isEmpty)
        try await l.setMyStatus(BattleStatus(ready: true, allyTeam: 0, side: 0), colour: nil)
        b = try await l.hostBattle(title: "", password: nil)
        XCTAssertEqual(b.bosses, [name])
        try await l.setMap("Red Comet Remake 1.8")
        let bot = try await l.addBot(shortName: "BARb", version: nil, options: ["profile": "easy"],
                                     status: BattleStatus(allyTeam: 1, side: 1))
        try await l.setModOptions(["maxunits": "600"])
        try await l.setStartBox(StartBox(left: 0, top: 0, right: 0.3, bottom: 1), allyTeam: 0)
        try await l.setStartBox(nil, allyTeam: 0)
        var forced = bot
        forced.status.handicap = 10
        try await l.force(bot.name, status: forced.status)
        try await l.say("lobby test from the BarLobby tests", to: .battle(b.id))
        _ = await log.wait { if case .chat(let m) = $0 { return m.text.hasPrefix("lobby test") }; return false }
        let now = await log.wait { e in
            if case .battle(let b) = e {
                return b.map.hasPrefix("Red Comet") && b.modOptions["maxunits"] == "600"
                    && b.bots.first?.options["profile"] == "easy" && b.bots.first?.status.handicap == 10
            }
            return false
        }
        XCTAssertNotNil(now, "battle state after the asks")
        _ = try await l.friends()

        if env["BAR_LOBBY_START"] == "1" {
            try await l.start()
            let go = await log.wait(120) { if case .gameStarting = $0 { return true }; return false }
            guard case .gameStarting(let g)? = go else { return XCTFail("no gameStarting") }
            XCTAssertEqual(g.host, "game.example.invalid")
            XCTAssertEqual(g.port, 8452)
            XCTAssertNotNil(g.scriptPassword)
            try await l.stopGame()
        }
        try await l.removeBot(name: bot.name)
        try await l.leaveBattle()
        await l.signOut()
    }

    func testInviteBetweenTwo() async throws {
        let (a, name) = try live()
        let second = try XCTUnwrap(env["BAR_LOBBY_SECOND"].flatMap { $0.isEmpty ? nil : $0 },
                                   "BAR_LOBBY_SECOND=<name>")
        let b = lobby()
        let logB = SpringLobbyTests.Log(b.events())
        _ = try await a.signIn(name: name, password: "")
        _ = try await b.signIn(name: second, password: "")
        let rooms = try await a.battles()
        let room = try XCTUnwrap(rooms.first { $0.founderName.hasPrefix("barhost") })
        _ = try await a.joinBattle(room.id, password: nil)
        try await a.invite(second, to: .battle(room.id))
        let inv = await logB.wait { if case .invite = $0 { return true }; return false }
        guard case .invite(let i)? = inv else { return XCTFail("no invite") }
        XCTAssertEqual(i.from.name, name)
        try await b.answerInvite(i.id, accept: true)
        try await a.say("psst", to: .direct(second))
        let dm = await logB.wait { if case .chat(let m) = $0 { return m.text == "psst" && m.target == .direct(name) }; return false }
        XCTAssertNotNil(dm)
        try await b.leaveBattle()
        try await a.leaveBattle()
        await b.signOut()
        await a.signOut()
    }
}
