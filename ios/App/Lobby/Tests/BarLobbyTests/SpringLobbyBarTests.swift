import Foundation
import Network
import XCTest
@testable import BarLobby

/// BAR's Teiserver on loopback, replaying its post-login order as it sends it to a client
/// with an unknown name (`:full`: no JOINEDBATTLE for other rooms, CLIENTSTATUS for bots
/// only), from spring_out.ex do_login_accepted (docs/cross-play.md, Spring sign-in).
/// Room 101 (SPADS host `[teh]host1`, alice playing, bob spectating) and room 102
/// (`[teh]host2`, in game).
final class FakeTeiserver: @unchecked Sendable {
    enum Mode { case normal, agreement, denied, queued, flood }

    let listener: NWListener
    let queue = DispatchQueue(label: "fake-teiserver")
    private(set) var received: [String] = []
    private(set) var loginTimes: [Date] = []
    private var clients: [NWConnection] = []
    private var name = ""
    private var beats = 0
    var mode = Mode.normal
    /// As for Chobby (`:partial`): JOINEDBATTLE for every room.
    var fullData = false
    /// Heartbeats before the login queue lets us in.
    var queueBeats = 4
    /// Room 101's boss when we join (BarManager's line).
    var room101Boss = "alice"
    /// Adds rooms 104 (looks empty, carol inside), 105 (empty) and 106 (password `letmein`).
    var spadsRooms = false
    // The scripted SPADS founder's state for our room.
    private var room = 0
    private var ready = false
    private var bosses: [String] = []
    private var vote: String?
    private var addedInGame = false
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
    func logins() -> [Date] { queue.sync { loginTimes } }
    func set(_ m: Mode) { queue.sync { mode = m } }
    func dropAll() { queue.sync { clients.forEach { $0.cancel() }; clients = [] } }
    func push(_ lines: String...) { queue.sync { for c in clients { for l in lines { send(c, l) } } } }

    /// Our account signed in from somewhere else: Teiserver kicks this session.
    func loggedOutElsewhere() {
        queue.sync {
            for c in clients { sendAndClose(c, "s.system.disconnect Logged out") }
            clients = []
        }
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

    private func send(_ c: NWConnection, _ lines: String...) { send(c, lines) }
    private func send(_ c: NWConnection, _ lines: [String]) {
        for l in lines { c.send(content: Data((l + "\n").utf8), completion: .idempotent) }
    }

    private func sendAndClose(_ c: NWConnection, _ line: String) {
        c.send(content: Data((line + "\n").utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    static let map = "Supreme Isthmus v2.1"
    static let teams = Data(#"{"101":{"teamSize":4,"nbTeams":2},"102":{"teamSize":"1","nbTeams":"2"}}"#.utf8)
        .base64EncodedString().replacingOccurrences(of: "=", with: "")

    private func loginLines() -> [String] {
        var l = ["ACCEPTED \(name)", "SERVERMSG @PROTOCOL_EXTENSIONS@ {\"ring:originator\":1}",
                 "MOTD Welcome to BAR", "MOTD Use 8201 for TLS",
                 "ADDUSER [teh]host1 GB 101 SPADS", "ADDUSER [teh]host2 GB 102 SPADS",
                 "ADDUSER [teh]host3 GB 103 SPADS", "ADDUSER alice DE 201 LuaLobby Chobby", "ADDUSER bob ?? 202 LuaLobby Chobby",
                 "ADDUSER phonefriend ?? 203 BAR Mobile", "ADDUSER carol FR 204 LuaLobby Chobby",
                 "ADDUSER \(name) ?? 300 BAR Mobile",
                 "BATTLEOPENED 101 0 0 [teh]host1 1.2.3.4 8452 16 0 0 0 Spring\t2026.09.03\t\(Self.map)\t8v8 | All Welcome\tBeyond All Reason test-29000-abc",
                 "UPDATEBATTLEINFO 101 2 0 0 \(Self.map)"]
        if fullData { l += ["JOINEDBATTLE 101 alice", "JOINEDBATTLE 101 bob"] }
        l += ["BATTLEOPENED 102 0 0 [teh]host2 1.2.3.5 8453 16 0 0 0 Spring\t2026.09.03\tGlacier Pass\t1v1\tBeyond All Reason test-29000-abc",
              "UPDATEBATTLEINFO 102 1 0 0 Glacier Pass",
              // The engine test group: another engine than the phone's, so hidden.
              "BATTLEOPENED 103 0 0 [teh]host3 1.2.3.6 8454 16 0 0 0 Spring\t2026.11.06\tGlacier Pass\tEngine test\tBeyond All Reason test-29000-abc",
              "UPDATEBATTLEINFO 103 1 0 0 Glacier Pass",
              "s.battle.teams \(Self.teams)",
              "CLIENTSTATUS [teh]host1 64", "CLIENTSTATUS [teh]host2 65", "CLIENTSTATUS [teh]host3 64",
              "s.user.list_relationships e30", "c.something.new 1"]
        if spadsRooms {
            // UPDATEBATTLEINFO's spectator count is the founder alone in each.
            for (id, pw) in [(104, 0), (105, 0), (106, 1)] {
                l += ["ADDUSER [teh]host\(id - 100) GB \(id) SPADS",
                      "BATTLEOPENED \(id) 0 0 [teh]host\(id - 100) 1.2.3.\(id - 100) \(8350 + id) 16 \(pw) 0 0 Spring\t2026.09.03\tGlacier Pass\tRoom \(id)\tBeyond All Reason test-29000-abc",
                      "UPDATEBATTLEINFO \(id) 1 0 0 Glacier Pass", "CLIENTSTATUS [teh]host\(id - 100) 64"]
            }
        }
        return l + ["LOGININFOEND"]
    }

    static func barManager(_ json: String) -> String { "* BarManager|" + json }

    /// What room `room`'s SPADS host says, as SAIDBATTLEEX from it (`* <text>`) or privately.
    private func spads(_ c: NWConnection, battle text: String) {
        send(c, "SAIDBATTLEEX [teh]host\(room - 100) * \(text)")
    }
    private func spads(_ c: NWConnection, privately text: String) {
        send(c, "SAIDPRIVATE [teh]host\(room - 100) \(text)")
    }
    private func stateLine(_ c: NWConnection) {
        spads(c, battle: "BarManager|{\"BattleStateChanged\": {\"locked\": \"unlocked\", \"teamSize\": \"1\", \"nbTeams\": \"2\", "
              + "\"boss\": \"\(bosses.joined(separator: ","))\"}}")
    }

    /// A SPADS command from us, answered as BAR's SPADS answers it (strings from spads.pl
    /// and barmanager.py, docs/cross-play.md, SPADS replies). Room 101 has alice playing,
    /// so asks there go to a vote; 105 is ours alone, so they are done at once.
    private func spadsCommand(_ c: NWConnection, _ text: String, inBattle: Bool) {
        let w = text.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
        let arg = w.count > 1 ? w[1] : ""
        let crowded = room == 101
        func callVote(_ command: String) {
            vote = command
            spads(c, battle: "\(name) called a vote for command \"\(command)\" [!vote y, !vote n, !vote b]")
            let words = command.split(separator: " ").map { "\"\($0)\"" }.joined(separator: ", ")
            spads(c, battle: "BarManager|{\"onVoteStart\": {\"user\": \"\(name)\", \"command\": [\(words)], "
                  + "\"manualVoters\": {\"\(name)\": \"yes\"}, \"remainingVoters\": {\"alice\": {}}}}")
        }
        switch w[0] {
        case "boss" where inBattle:
            if crowded {
                spads(c, battle: "\(name), you are not allowed to call command \"callvote boss\" in current context (there is more than one player in the lobby)")
            } else {
                bosses = [arg]
                spads(c, battle: "Boss mode enabled for \(arg)")
                stateLine(c)
            }
        case "unboss" where inBattle:
            bosses = []
            spads(c, battle: "Boss mode disabled by \(name)")
            stateLine(c)
        case "map":
            if arg == "Nowhere" {
                spads(c, privately: "Could not find matching map for \"\(arg)\" in current map list")
            } else if crowded {
                callVote("set map \(arg)")
            } else {
                spads(c, privately: "Map changed: \(arg)")
                spads(c, battle: "Map changed by \(name): \(arg)")
                send(c, "UPDATEBATTLEINFO \(room) 1 0 0 \(arg)")
            }
        case "bset":
            let kv = arg.split(separator: " ").map(String.init)
            spads(c, privately: "Battle setting changed (\(kv[0].lowercased())=\(kv[1]))")
            spads(c, battle: "Battle setting changed by \(name) (\(kv[0].lowercased())=\(kv[1]))")
            send(c, "SETSCRIPTTAGS game/modoptions/\(kv[0].lowercased())=\(kv[1])")
        case "start":
            if !ready {
                spads(c, privately: "Unable to start game, \(name) is not ready")
            } else {
                spads(c, battle: "Launching game...")
                send(c, "CLIENTSTATUS [teh]host\(room - 100) 65")
            }
        case "vote":
            guard let v = vote else {
                spads(c, privately: "\(name), you cannot vote currently, there is no vote in progress.")
                return
            }
            spads(c, battle: "Vote in progress: \"\(v)\" [y:2/2, n:0/2] (24s remaining)")
        case "password":
            spads(c, privately: "Your password has been set to \"\(arg)\"")
        case "joinas" where inBattle && arg == "spec":
            // spads.pl hJoinAs: /adduser with our script password, once.
            if addedInGame {
                spads(c, battle: "Player \"\(name)\" has already been added in game")
            } else {
                addedInGame = true
                spads(c, battle: "Adding user \(name) as spectator")
            }
        default:
            spads(c, privately: "Invalid command \"\(w[0])\"")
        }
    }

    /// Alice votes yes: the vote passes and SPADS does what was asked.
    func alicePassesVote() {
        queue.sync {
            guard let c = clients.first, let v = vote else { return }
            vote = nil
            spads(c, battle: "Vote for command \"\(v)\" passed.")
            spads(c, battle: "BarManager|{\"onVoteStop\": {\"voteResult\": 1}}")
            if v.hasPrefix("set map ") {
                let map = String(v.dropFirst(8))
                spads(c, battle: "Map changed by \(name): \(map)")
                send(c, "UPDATEBATTLEINFO 101 2 0 0 \(map)")
            }
        }
    }

    private func answer(_ c: NWConnection, _ line: String) {
        let w = line.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = w.count > 1 ? w[1] : ""
        switch w[0] {
        case "PING": send(c, "PONG")
        case "LOGIN":
            name = String(rest.split(separator: " ")[0])
            loginTimes.append(Date())
            switch mode {
            case .normal: send(c, loginLines())
            case .agreement: send(c, "AGREEMENT Code of conduct applies.", "AGREEMENT Enter the code we emailed.", "AGREEMENT ", "AGREEMENTEND")
            case .denied: send(c, "DENIED Invalid password")
            case .queued: beats = 0; send(c, "QUEUED")
            case .flood: sendAndClose(c, "s.system.disconnect Flood protection")
            }
        case "REGISTER":
            let name = rest.split(separator: " ").first.map(String.init) ?? ""
            send(c, name == "taken" ? "REGISTRATIONDENIED Username already taken" : "REGISTRATIONACCEPTED")
        case "CONFIRMAGREEMENT":
            if rest == "1234" { send(c, loginLines()) } else { send(c, "DENIED Incorrect code") }
        case "c.auth.login_queue_heartbeat":
            beats += 1
            send(c, beats >= queueBeats ? loginLines() : ["QUEUED"])
        case "JOINBATTLE":
            // JOINBATTLE <id> <password or empty> <script password>, as Teiserver needs all three.
            let p = rest.split(separator: " ").map(String.init)
            guard p.count == 3, let id = Int(p[0]) else { send(c, "SERVERMSG No incoming command match"); return }
            let pw = p[2]
            if id == 106, p[1] != "letmein" { send(c, "JOINBATTLEFAILED Invalid password"); return }
            room = id
            ready = false
            vote = nil
            let player = 1024 | 1 << 22, spec = 1 << 22
            if id == 101 {
                bosses = room101Boss.isEmpty ? [] : [room101Boss]
                send(c, "JOINBATTLE 101 0", "JOINEDBATTLE 101 \(name) \(pw)",
                     "SETSCRIPTTAGS game/modoptions/maxunits=2000",
                     "CLIENTBATTLESTATUS [teh]host1 0 0", "CLIENTBATTLESTATUS alice \(player) 255",
                     "CLIENTBATTLESTATUS bob \(spec) 255", "REQUESTBATTLESTATUS",
                     "SAIDBATTLEEX [teh]host1 * BarManager|{\"BattleStateChanged\": {\"locked\": \"unlocked\", "
                     + "\"autoBalance\": \"advanced\", \"teamSize\": \"3\", \"nbTeams\": \"2\", \"preset\": \"team\", \"boss\": \"\(room101Boss)\"}}")
            } else {
                bosses = []
                let host = "[teh]host\(id - 100)"
                send(c, "JOINBATTLE \(id) 0", "JOINEDBATTLE \(id) \(name) \(pw)", "CLIENTBATTLESTATUS \(host) 0 0")
                if id == 104 { send(c, "CLIENTBATTLESTATUS carol \(player) 255") }
                send(c, "REQUESTBATTLESTATUS")
                stateLine(c)
                // Room 102's game runs: SPADS's welcomeMsgInGame (BAR's spads.conf), said
                // to us alone (SAYBATTLEPRIVATEEX, which reaches us as SAIDBATTLEEX).
                if id == 102 {
                    addedInGame = false
                    spads(c, battle: "Hi \(name) (Newbie), welcome to [teh]host2 .")
                    spads(c, battle: "A game is in progress since 12 minutes and 5 seconds.")
                    spads(c, battle: "Say \"!joinas spec\" to watch as a spectator")
                }
            }
        case "MYBATTLESTATUS":
            let p = rest.split(separator: " ")
            ready = (Int(p[0]) ?? 0) & 2 != 0
            send(c, "CLIENTBATTLESTATUS \(name) \(p[0]) \(p[1])")
        case "LEAVEBATTLE":
            send(c, "LEFTBATTLE \(room) \(name)")
            room = 0
        case "SAYBATTLE":
            // Teiserver echoes battle chat to everyone in the room, us too.
            send(c, "SAIDBATTLE \(name) \(rest)")
            if rest.hasPrefix("!") { spadsCommand(c, rest, inBattle: true) }
        case "SAYPRIVATE":
            let (to, text) = SpringLobby.split(rest)
            if to == "[teh]host\(room - 100)", text.hasPrefix("!") { spadsCommand(c, text, inBattle: false) }
        case "FRIENDLIST": send(c, "FRIENDLISTBEGIN", "FRIENDLIST userName=alice", "FRIENDLISTEND")
        case "FRIENDREQUESTLIST": send(c, "FRIENDREQUESTLISTBEGIN", "FRIENDREQUESTLISTEND")
        default: break
        }
    }
}

final class SpringLobbyBarTests: XCTestCase {
    let userID = "3456789012 0123456789abcdef"

    func fake(_ change: (inout SpringLobby.Options) -> Void = { _ in }) throws -> (FakeTeiserver, SpringLobby) {
        let f = try FakeTeiserver()
        var o = SpringLobby.Options.bar(userID: userID)
        o.host = "127.0.0.1"
        o.port = f.port
        o.timeout = 3
        o.reconnectSpacing = 0.4
        o.queueHeartbeat = 0.3
        change(&o)
        return (f, SpringLobby(options: o))
    }

    typealias Log = SpringLobbyTests.Log

    func lastRooms(_ log: Log) -> [BattleSummary] {
        log.all.compactMap { e -> [BattleSummary]? in if case .battles(let s) = e { return s }; return nil }.last ?? []
    }

    func testUserID() {
        let id = SpringLobby.newUserID()
        XCTAssertTrue(SpringLobby.validUserID(id), id)
        XCTAssertNotEqual(id, SpringLobby.newUserID())
        XCTAssertFalse(SpringLobby.validUserID("0"))
        XCTAssertFalse(SpringLobby.validUserID("4294967296 0123456789abcdef"))
        XCTAssertFalse(SpringLobby.validUserID("12 0123456789ABCDEF"))
        XCTAssertFalse(SpringLobby.validUserID("12 0123456789abcde"))
    }

    /// The real post-login order, `:full`: rooms with unknown player counts, max players
    /// from s.battle.teams, our own room from its statuses and SPADS's BarManager line.
    func testRoomListAndOwnRoom() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        let me = try await l.signIn(name: "kestrel", password: "secret")
        XCTAssertEqual(me.name, "kestrel")
        let login = try XCTUnwrap(f.lines().first { $0.hasPrefix("LOGIN ") })
        XCTAssertEqual(login, "LOGIN kestrel \(SpringLobby.hash("secret")) 0 * BAR Mobile\t\(userID)\tb sp")
        _ = await log.wait { _ in self.lastRooms(log).first?.maxPlayers == 8 }
        let rooms = lastRooms(log)
        XCTAssertEqual(rooms.map(\.id), [101, 102])
        XCTAssertEqual(rooms.map(\.maxPlayers), [8, 2])
        XCTAssertEqual(rooms.map(\.teamSize), [4, 1])
        XCTAssertEqual(rooms.map(\.teamCount), [2, 2])
        XCTAssertEqual(rooms.map(\.playersKnown), [false, false])
        XCTAssertEqual(rooms.map(\.players), [0, 0])
        // UPDATEBATTLEINFO's spectator count less the founder.
        XCTAssertEqual(rooms.map(\.spectators), [1, 0])
        XCTAssertEqual(rooms.map(\.inGame), [false, true])
        XCTAssertEqual(rooms.first?.title, "8v8 | All Welcome")
        // No room bots' channel and no !status on BAR.
        XCTAssertFalse(f.lines().contains { $0.hasPrefix("JOIN ") })
        let people = try await l.people()
        XCTAssertEqual(people.first { $0.name == "alice" }?.isPC, true)
        XCTAssertEqual(people.first { $0.name == "phonefriend" }?.isPC, false)
        XCTAssertNil(people.first { $0.name == "[teh]host1" }, "SPADS hosts are bots")

        f.push("s.battle.update_lobby_title 102\t1v1 | Ranked")
        _ = await log.wait { _ in self.lastRooms(log).last?.title == "1v1 | Ranked" }
        XCTAssertEqual(lastRooms(log).last?.title, "1v1 | Ranked")

        let b = try await l.joinBattle(101, password: nil)
        XCTAssertEqual(Set(b.users.map(\.id)), ["alice", "bob", "kestrel"])
        XCTAssertEqual(b.user("bob")?.isSpectator, true)
        XCTAssertFalse(f.lines().contains { $0.contains("!status") })
        let state = await log.wait { if case .battle(let b) = $0 { return b.bosses == ["alice"] }; return false }
        guard case .battle(let room)? = state else { return XCTFail("no BarManager state") }
        XCTAssertEqual(room.maxPlayers, 6)
        XCTAssertFalse(room.locked)
        // The summary follows the room event.
        _ = await log.wait { _ in self.lastRooms(log).first { $0.id == 101 }?.bosses == ["alice"] }
        let own = lastRooms(log).first { $0.id == 101 }
        XCTAssertEqual(own?.playersKnown, true)
        XCTAssertEqual(own?.players, 2)
        XCTAssertEqual(own?.bosses, ["alice"])

        // The same line from a player is chat, not room state.
        f.push("SAIDBATTLEEX alice * BarManager|{\"BattleStateChanged\": {\"boss\": \"alice,bob\"}}")
        let chat = await log.wait { if case .chat(let m) = $0 { return m.from.name == "alice" }; return false }
        XCTAssertNotNil(chat)
        f.push("SAIDBATTLEEX [teh]host1 * BarManager|{\"BattleStateChanged\": {\"boss\": \"\"}}")
        let unbossed = await log.wait { if case .battle(let b) = $0 { return b.bosses.isEmpty }; return false }
        XCTAssertNotNil(unbossed)
        await l.signOut()
    }

    /// BAR sends no start time: a room already running at sign in has none; one whose
    /// founder we see go in game starts then, and loses it when the game ends.
    func testStartSeenFromStatus() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        _ = await log.wait { _ in self.lastRooms(log).first?.maxPlayers == 8 }
        XCTAssertEqual(lastRooms(log).map(\.inGame), [false, true])
        XCTAssertEqual(lastRooms(log).map { $0.startedAt == nil }, [true, true])
        let before = Date()
        f.push("CLIENTSTATUS [teh]host1 65")
        _ = await log.wait { _ in self.lastRooms(log).first?.inGame == true }
        let started = try XCTUnwrap(lastRooms(log).first?.startedAt)
        XCTAssertGreaterThanOrEqual(started.timeIntervalSince(before), 0)
        XCTAssertLessThan(started.timeIntervalSince(before), 3)
        XCTAssertNil(lastRooms(log).last?.startedAt, "running at sign in: not known")
        f.push("CLIENTSTATUS [teh]host1 64")
        _ = await log.wait { _ in self.lastRooms(log).first?.inGame == false }
        XCTAssertNil(lastRooms(log).first?.startedAt)
        await l.signOut()
    }

    /// When the server does send everyone's rooms (JOINEDBATTLE for other rooms), counts
    /// are known: members with the founder, less spectators.
    func testFullDataCounts() async throws {
        let (f, l) = try fake()
        f.fullData = true
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        _ = await log.wait { _ in self.lastRooms(log).first?.maxPlayers == 8 }
        let r = try XCTUnwrap(lastRooms(log).first)
        XCTAssertTrue(r.playersKnown)
        XCTAssertEqual(r.players, 1)
        XCTAssertEqual(r.spectators, 1)
        await l.signOut()
    }

    /// Rooms on another engine than the phone's are left out of the list and cannot be
    /// joined, as Chobby hides them; the count is kept for the header.
    func testEngineFilter() async throws {
        XCTAssertTrue(PhoneEngine.runs("spring 2026.09.03"))
        XCTAssertTrue(PhoneEngine.runs("recoil_2026.09.03"))
        XCTAssertFalse(PhoneEngine.runs("spring 2026.11.06"))
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        _ = await log.wait { _ in self.lastRooms(log).first?.maxPlayers == 8 }
        let ids = try await l.battles().map(\.id)
        XCTAssertEqual(ids, [101, 102])
        let hidden = await l.hiddenRooms
        XCTAssertEqual(hidden, 1)
        do { _ = try await l.joinBattle(103, password: nil); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("This room runs another engine (Spring 2026.11.06)"))
        }
        XCTAssertFalse(f.lines().contains { $0.hasPrefix("JOINBATTLE") })
        await l.signOut()
        // A phone on the other engine sees the other way round.
        let (f2, other) = try fake { $0.engineVersion = "2026.11.06" }
        _ = try await other.signIn(name: "kestrel", password: "secret")
        XCTAssertFalse(f2.logins().isEmpty)
        let otherIDs = try await other.battles().map(\.id)
        XCTAssertEqual(otherIDs, [103])
        await other.signOut()
    }

    func lastRoom(_ log: Log) -> Battle? {
        log.all.compactMap { e -> Battle? in if case .battle(let b) = e { return b }; return nil }.last
    }

    /// hostBattle takes an empty SPADS room with !boss: room 104 looks empty from outside
    /// but carol is in it, so it moves on to 105. Then map, an option, a refusal, start
    /// refused while not ready, start to gameStarting with the room's address and our
    /// script password, unboss, leave. Nothing ever says !password to SPADS.
    func testSpadsHostAndStart() async throws {
        let (f, l) = try fake()
        f.spadsRooms = true
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        let b = try await l.hostBattle(title: "mine", password: nil)
        XCTAssertEqual(b.id, 105)
        XCTAssertEqual(b.bosses, ["kestrel"])
        let sent = f.lines()
        let joins = sent.filter { $0.hasPrefix("JOINBATTLE ") }
        XCTAssertEqual(joins.map { $0.split(separator: " ")[1] }, ["104", "105"])
        XCTAssertTrue(joins.allSatisfy { $0.split(separator: " ")[2] == "empty" })
        XCTAssertEqual(sent.filter { $0 == "LEAVEBATTLE" }.count, 1)
        XCTAssertTrue(sent.contains("SAYBATTLE !boss kestrel"))
        do { _ = try await l.hostBattle(title: "mine", password: "pw"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("BAR's rooms take no password from the phone"))
        }

        try await l.setMap("Comet Catcher Remake 1.8")
        XCTAssertTrue(f.lines().contains("SAYPRIVATE [teh]host5 !map Comet Catcher Remake 1.8"))
        _ = await log.wait { _ in self.lastRoom(log)?.map == "Comet Catcher Remake 1.8" }
        XCTAssertEqual(lastRoom(log)?.map, "Comet Catcher Remake 1.8")
        do { try await l.setMap("Nowhere"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("Could not find matching map for \"Nowhere\" in current map list"))
        }
        try await l.setModOptions(["MaxUnits": "500"])
        XCTAssertTrue(f.lines().contains("SAYPRIVATE [teh]host5 !bset MaxUnits 500"))
        do { try await l.setRoomPassword("x"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("BAR's rooms take no password from the phone"))
        }

        do { try await l.start(); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .notReady(["kestrel"]))
        }
        let mine = try XCTUnwrap(lastRoom(log)?.user("kestrel"))
        var st = mine.status
        st.ready = true
        try await l.setMyStatus(st, colour: nil)
        try await Task.sleep(nanoseconds: 300_000_000)
        try await l.start()
        let go = await log.wait { if case .gameStarting = $0 { return true }; return false }
        guard case .gameStarting(let launch)? = go else { return XCTFail("no gameStarting") }
        let script = try XCTUnwrap(joins.last?.split(separator: " ").last.map(String.init))
        XCTAssertEqual(launch.host, "1.2.3.5")
        XCTAssertEqual(launch.port, 8455)
        XCTAssertEqual(launch.scriptPassword, script)
        XCTAssertEqual(launch.playerName, "kestrel")
        XCTAssertFalse(launch.spectator)

        try await l.setBoss(nil)
        XCTAssertTrue(f.lines().contains("SAYBATTLE !unboss *"))
        try await l.leaveBattle()
        let left = await log.wait { if case .leftBattle = $0 { return true }; return false }
        XCTAssertNotNil(left)
        XCTAssertFalse(f.lines().contains { $0.contains("!password") })
        await l.signOut()
    }

    /// Joining room 102, whose game runs: we join as a spectator, the room's start time
    /// comes from SPADS's welcome, and rejoinGame says `!joinas spec` in the room and,
    /// once SPADS adds us, sends gameStarting as a spectator with the room's address and
    /// our script password (Chobby's RejoinBattle on BAR). Again: SPADS says we are
    /// already in, and it launches again. Once the game ends there is nothing to watch.
    func testWatchRunningRoom() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        _ = await log.wait { _ in self.lastRooms(log).first?.maxPlayers == 8 }
        let before = Date()
        let b = try await l.joinBattle(102, password: nil)
        XCTAssertTrue(b.inGame)
        _ = await log.wait { _ in self.lastRoom(log)?.user("kestrel") != nil }
        try await Task.sleep(nanoseconds: 200_000_000)
        let status = try XCTUnwrap(f.lines().last { $0.hasPrefix("MYBATTLESTATUS ") })
        let bits = try XCTUnwrap(Int(status.split(separator: " ")[1]))
        XCTAssertEqual(bits & 1024, 0, "a running room is joined as a spectator")
        _ = await log.wait { _ in self.lastRoom(log)?.startedAt != nil }
        let started = try XCTUnwrap(lastRoom(log)?.startedAt)
        XCTAssertEqual(before.timeIntervalSince(started), 725, accuracy: 3)
        _ = await log.wait { _ in self.lastRoom(log)?.user("kestrel")?.status.isPlayer == false }
        XCTAssertEqual(lastRoom(log)?.user("kestrel")?.isSpectator, true)

        try await l.rejoinGame()
        XCTAssertTrue(f.lines().contains("SAYBATTLE !joinas spec"))
        let go = await log.wait { if case .gameStarting = $0 { return true }; return false }
        guard case .gameStarting(let launch)? = go else { return XCTFail("no gameStarting") }
        let join = try XCTUnwrap(f.lines().last { $0.hasPrefix("JOINBATTLE ") })
        XCTAssertEqual(launch.host, "1.2.3.5")
        XCTAssertEqual(launch.port, 8453)
        XCTAssertEqual(launch.scriptPassword, String(join.split(separator: " ")[3]))
        XCTAssertEqual(launch.playerName, "kestrel")
        XCTAssertTrue(launch.spectator)

        try await l.rejoinGame()
        func starts() -> Int { log.all.filter { if case .gameStarting = $0 { return true }; return false }.count }
        _ = await log.wait { _ in starts() == 2 }
        XCTAssertEqual(starts(), 2)
        XCTAssertEqual(f.lines().filter { $0 == "SAYBATTLE !joinas spec" }.count, 2)

        f.push("CLIENTSTATUS [teh]host2 64")
        _ = await log.wait { _ in self.lastRoom(log)?.inGame == false }
        do { try await l.rejoinGame(); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("No game is running in this room"))
        }
        try await l.leaveBattle()
        await l.signOut()
    }

    func testSpadsAge() {
        XCTAssertEqual(SpringLobby.spadsAge("A game is in progress since 12 minutes and 5 seconds."), 725)
        XCTAssertEqual(SpringLobby.spadsAge("A game is in progress since 1 hour, 2 minutes and 1 second."), 3721)
        XCTAssertEqual(SpringLobby.spadsAge("A game is in progress since 40 seconds."), 40)
        XCTAssertNil(SpringLobby.spadsAge("A game is in progress since unknown."))
    }

    /// Room 101 has another player, so SPADS puts an ask to a vote: setMap throws
    /// voteStarted, the vote shows in the room, our !vote is answered with its state, and
    /// alice passing it changes the map. Refusals come back in SPADS's words.
    func testSpadsVoteAndRefusals() async throws {
        let (f, l) = try fake()
        f.room101Boss = ""
        f.spadsRooms = true
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        do { _ = try await l.joinBattle(106, password: "nope"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .wrongPassword)
        }
        let pw = try await l.joinBattle(106, password: "letmein")
        XCTAssertEqual(pw.id, 106)
        _ = try await l.joinBattle(101, password: nil)
        XCTAssertTrue(f.lines().contains("LEAVEBATTLE"))
        do { try await l.setMap("Comet Catcher Remake 1.8"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .voteStarted("set map Comet Catcher Remake 1.8"))
        }
        let started = await log.wait { if case .voteStarted = $0 { return true }; return false }
        guard case .voteStarted(let command, let by)? = started else { return XCTFail("no voteStarted") }
        XCTAssertEqual(command, "set map Comet Catcher Remake 1.8")
        XCTAssertEqual(by, "kestrel")
        _ = await log.wait { _ in self.lastRoom(log)?.vote?.yes == ["kestrel"] }
        let v = try XCTUnwrap(lastRoom(log)?.vote)
        XCTAssertEqual(v.command, "set map Comet Catcher Remake 1.8")
        XCTAssertEqual(v.need, 2)
        XCTAssertGreaterThan(v.ends.timeIntervalSinceNow, 20)

        try await l.vote(true)
        _ = await log.wait { _ in (self.lastRoom(log)?.vote?.ends.timeIntervalSinceNow ?? 99) < 25 }
        XCTAssertEqual(lastRoom(log)?.vote?.need, 2)
        f.alicePassesVote()
        _ = await log.wait { _ in self.lastRoom(log)?.map == "Comet Catcher Remake 1.8" }
        XCTAssertNil(lastRoom(log)?.vote)
        XCTAssertEqual(lastRoom(log)?.map, "Comet Catcher Remake 1.8")
        let passed = log.all.contains { if case .chat(let m) = $0 { return m.isSystem && m.text.hasPrefix("Vote for command") }; return false }
        XCTAssertTrue(passed, "SPADS's line shows without its * ")

        do { try await l.setBoss("kestrel"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused(
                "You are not allowed to call command \"callvote boss\" in current context (there is more than one player in the lobby)"))
        }
        do { try await l.vote(true); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("You cannot vote currently, there is no vote in progress."))
        }
        await l.signOut()
    }

    func testAgreementCode() async throws {
        let (f, l) = try fake()
        f.set(.agreement)
        let log = Log(l.events())
        do { _ = try await l.signIn(name: "newbie", password: "secret"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .emailCodeNeeded)
        }
        let e = await log.wait { if case .emailCodeNeeded = $0 { return true }; return false }
        guard case .emailCodeNeeded(let text)? = e else { return XCTFail("no agreement") }
        XCTAssertEqual(text, "Code of conduct applies.\nEnter the code we emailed.")
        do { _ = try await l.confirmAgreement(code: "0000"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .denied("Incorrect code"))
        }
        let u = try await l.confirmAgreement(code: " 1234 ")
        XCTAssertEqual(u.name, "newbie")
        XCTAssertTrue(f.lines().contains("CONFIRMAGREEMENT 1234"))
        XCTAssertEqual(f.logins().count, 1)
        let rooms = try await l.battles()
        XCTAssertEqual(rooms.count, 2)
        await l.signOut()
    }

    /// Make an account (REGISTER), then the first sign-in asks for the email code, as
    /// bar-register found on the real server.
    func testRegisterThenCode() async throws {
        let (f, l) = try fake()
        try await l.register(name: "new_one[x]", password: "secret", email: " me@example.com ")
        XCTAssertTrue(f.lines().contains("REGISTER new_one[x] \(SpringLobby.hash("secret")) me@example.com"))
        XCTAssertFalse(f.lines().contains { $0.hasPrefix("LOGIN ") }, "register only registers")
        f.set(.agreement)
        do { _ = try await l.signIn(name: "new_one[x]", password: "secret"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .emailCodeNeeded)
        }
        let u = try await l.confirmAgreement(code: "1234")
        XCTAssertEqual(u.name, "new_one[x]")
        await l.signOut()
    }

    func testRegisterDenied() async throws {
        let (f, l) = try fake()
        do { try await l.register(name: "taken", password: "secret", email: "me@example.com"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .denied("Username already taken"))
        }
        XCTAssertEqual(f.lines().count, 1)
    }

    /// Bad names, no password or no email are refused before connecting; our own lobby
    /// has no REGISTER.
    func testRegisterChecks() async throws {
        let (f, l) = try fake()
        for (n, p, e) in [("bad name", "x", "a@b.c"), (String(repeating: "a", count: 21), "x", "a@b.c"),
                          ("a-b", "x", "a@b.c"), ("ok", "", "a@b.c"), ("ok", "x", "nope")] {
            do { try await l.register(name: n, password: p, email: e); XCTFail(n) } catch {
                guard case .refused? = error as? LobbyError else { return XCTFail("\(n): \(error)") }
            }
        }
        XCTAssertTrue(SpringLobby.validBarName("Abc_[09]"))
        XCTAssertTrue(SpringLobby.validBarName(String(repeating: "a", count: 20)))
        XCTAssertFalse(SpringLobby.validBarName(""))
        XCTAssertFalse(SpringLobby.validBarName("caf\u{E9}"))
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(f.lines().isEmpty)
        let own = SpringLobby(options: SpringLobby.Options())
        do { try await own.register(name: "ok", password: "x", email: "a@b.c"); XCTFail() } catch {
            guard case .refused? = error as? LobbyError else { return XCTFail("\(error)") }
        }
    }

    func testDeniedNeverRetries() async throws {
        let (f, l) = try fake()
        f.set(.denied)
        do { _ = try await l.signIn(name: "kestrel", password: "wrong"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .denied("Invalid password"))
        }
        // Signed in, then a reconnect is refused: it stops there.
        f.set(.normal)
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        f.set(.denied)
        f.dropAll()
        let out = await log.wait { if case .connection(.signedOut) = $0 { return true }; return false }
        XCTAssertNotNil(out)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(f.logins().count, 3)
    }

    func testLoggedOutElsewhereStops() async throws {
        let (f, l) = try fake()
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        f.loggedOutElsewhere()
        let e = await log.wait { if case .signedInElsewhere = $0 { return true }; return false }
        XCTAssertNotNil(e)
        try await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(f.logins().count, 1)
    }

    /// Automatic sign-ins stay at least `reconnectSpacing` apart, also when each fails at once.
    func testReconnectSpacing() async throws {
        let (f, l) = try fake { $0.reconnectSpacing = 0.5 }
        let log = Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        f.set(.flood)
        f.dropAll()
        _ = await log.wait(6) { _ in f.logins().count >= 3 }
        f.set(.normal)
        let back = await log.wait(8) { _ in
            log.all.filter { if case .connection(.online) = $0 { return true }; return false }.count >= 2
        }
        XCTAssertNotNil(back)
        let times = f.logins()
        XCTAssertGreaterThanOrEqual(times.count, 4)
        for (a, b) in zip(times, times.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.timeIntervalSince(a), 0.45)
        }
        let reason = log.all.contains { if case .connection(.offline(let w)) = $0 { return w.hasSuffix("Flood protection") }; return false }
        XCTAssertTrue(reason)
        await l.signOut()
    }

    /// QUEUED: heartbeats until let in, past the usual answer timeout.
    func testLoginQueue() async throws {
        let (f, l) = try fake { $0.timeout = 1 }
        f.set(.queued)
        let log = Log(l.events())
        let u = try await l.signIn(name: "kestrel", password: "secret")
        XCTAssertEqual(u.name, "kestrel")
        XCTAssertGreaterThanOrEqual(f.lines().filter { $0 == "c.auth.login_queue_heartbeat" }.count, 4)
        XCTAssertTrue(log.all.contains { if case .loginQueued = $0 { return true }; return false })
        await l.signOut()
    }

    func testRefusedBeforeConnecting() async throws {
        let (f, l) = try fake()
        do { _ = try await l.signIn(name: "kestrel", password: ""); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("Enter your BAR password"))
        }
        let (_, zero) = try fake { $0.userID = "0" }
        do { _ = try await zero.signIn(name: "kestrel", password: "secret"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("This phone has no BAR user ID"))
        }
        XCTAssertTrue(f.logins().isEmpty)
        _ = try await l.signIn(name: "kestrel", password: "secret")
        do { _ = try await l.rename(to: "kestrel2"); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("Rename your account on BAR's website"))
        }
        XCTAssertFalse(f.lines().contains { $0.hasPrefix("RENAMEACCOUNT") })
        await l.signOut()
    }

    /// The room's game and map come onto the phone while we are in it: refreshSync sends
    /// our status again, now synced, and nothing when the bit has not changed.
    func testRefreshSync() async throws {
        final class Have: @unchecked Sendable {
            private let lock = NSLock()
            private var on = false
            private var asked: [String] = []
            var value: Bool { get { lock.lock(); defer { lock.unlock() }; return on }
                              set { lock.lock(); on = newValue; lock.unlock() } }
            var questions: [String] { lock.lock(); defer { lock.unlock() }; return asked }
            func ask(_ q: String) -> Bool { lock.lock(); defer { lock.unlock() }; asked.append(q); return on }
        }
        let have = Have()
        let (f, l) = try fake { o in o.hasContent = { map, game in have.ask("\(game) / \(map)") } }
        func statuses() -> [BattleStatus] {
            f.lines().filter { $0.hasPrefix("MYBATTLESTATUS ") }
                .map { SpringLobby.decode(Int($0.split(separator: " ")[1])!) }
        }
        func waitStatuses(_ n: Int) async {
            for _ in 0..<60 where statuses().count < n { try? await Task.sleep(nanoseconds: 50_000_000) }
        }
        await l.refreshSync()
        _ = try await l.signIn(name: "kestrel", password: "secret")
        _ = try await l.joinBattle(102, password: nil)
        await waitStatuses(1)
        XCTAssertEqual(statuses().map(\.sync), [.unsynced])
        await l.refreshSync()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(statuses().count, 1, "nothing changed: nothing sent")

        have.value = true
        await l.refreshSync()
        await waitStatuses(2)
        let sent = statuses()
        XCTAssertEqual(sent.map(\.sync), [.unsynced, .synced])
        XCTAssertEqual(sent.last?.allyTeam, sent.first?.allyTeam, "the rest of the status kept")
        XCTAssertEqual(Set(have.questions), ["Beyond All Reason test-29000-abc / Glacier Pass"])
        await l.signOut()
    }

    /// Never near Teiserver's 200 commands a minute.
    func testCommandCap() async throws {
        let (f, l) = try fake()
        _ = try await l.signIn(name: "kestrel", password: "secret")
        for i in 0..<200 { try await l.say("hi \(i)", to: .direct("alice")) }
        try await Task.sleep(nanoseconds: 500_000_000)
        let sent = f.lines().filter { !$0.hasPrefix("LOGIN") }
        XCTAssertLessThan(f.lines().count, 160)
        XCTAssertGreaterThan(sent.filter { $0.hasPrefix("SAYPRIVATE alice") }.count, 100)
        await l.signOut()
    }
}
