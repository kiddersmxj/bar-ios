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
                 "ADDUSER alice DE 201 LuaLobby Chobby", "ADDUSER bob ?? 202 LuaLobby Chobby",
                 "ADDUSER phonefriend ?? 203 BAR Mobile", "ADDUSER \(name) ?? 300 BAR Mobile",
                 "BATTLEOPENED 101 0 0 [teh]host1 1.2.3.4 8452 16 0 0 0 Spring\t2026.09.03\t\(Self.map)\t8v8 | All Welcome\tBeyond All Reason test-29000-abc",
                 "UPDATEBATTLEINFO 101 2 0 0 \(Self.map)"]
        if fullData { l += ["JOINEDBATTLE 101 alice", "JOINEDBATTLE 101 bob"] }
        l += ["BATTLEOPENED 102 0 0 [teh]host2 1.2.3.5 8453 16 0 0 0 Spring\t2026.09.03\tGlacier Pass\t1v1\tBeyond All Reason test-29000-abc",
              "UPDATEBATTLEINFO 102 1 0 0 Glacier Pass",
              "s.battle.teams \(Self.teams)",
              "CLIENTSTATUS [teh]host1 64", "CLIENTSTATUS [teh]host2 65",
              "s.user.list_relationships e30", "c.something.new 1",
              "LOGININFOEND"]
        return l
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
            let pw = rest.split(separator: " ").last.map(String.init) ?? ""
            let player = 1024 | 1 << 22, spec = 1 << 22
            send(c, "JOINBATTLE 101 0", "JOINEDBATTLE 101 \(name) \(pw)",
                 "SETSCRIPTTAGS game/modoptions/maxunits=2000",
                 "CLIENTBATTLESTATUS [teh]host1 0 0", "CLIENTBATTLESTATUS alice \(player) 255",
                 "CLIENTBATTLESTATUS bob \(spec) 255", "REQUESTBATTLESTATUS",
                 "SAIDBATTLEEX [teh]host1 * BarManager|{\"BattleStateChanged\": {\"locked\": \"unlocked\", "
                 + "\"autoBalance\": \"advanced\", \"teamSize\": \"3\", \"nbTeams\": \"2\", \"preset\": \"team\", \"boss\": \"alice\"}}")
        case "MYBATTLESTATUS":
            let p = rest.split(separator: " ")
            send(c, "CLIENTBATTLESTATUS \(name) \(p[0]) \(p[1])")
        case "LEAVEBATTLE": send(c, "LEFTBATTLE 101 \(name)")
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
