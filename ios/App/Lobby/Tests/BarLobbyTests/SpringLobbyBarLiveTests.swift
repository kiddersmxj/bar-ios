import Foundation
import XCTest
@testable import BarLobby

/// Against BAR's own lobby (server4:8200), as the test account. BAR_LIVE=1. The account
/// is read from `~/.bar-test.env` (BAR_TEST_NAME, BAR_TEST_PASSWORD, BAR_TEST_USER_ID,
/// written by lobby/bin/bar-register), never from the environment, and the password is
/// never printed. Signs in, lists rooms, signs out: nothing else is sent. BAR allows 3
/// logins per 10 s and 4 per user per minute, so run it rarely.
final class SpringLobbyBarLiveTests: XCTestCase {
    func account() throws -> (name: String, password: String, userID: String) {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BAR_LIVE"] == "1", "BAR_LIVE=1 signs in to BAR's lobby")
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".bar-test.env")
        let text = try String(contentsOf: path, encoding: .utf8)
        var v: [String: String] = [:]
        for line in text.split(separator: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            v[String(line[..<eq])] = String(line[line.index(after: eq)...])
        }
        let name = try XCTUnwrap(v["BAR_TEST_NAME"].flatMap { $0.isEmpty ? nil : $0 }, "no BAR_TEST_NAME")
        let password = try XCTUnwrap(v["BAR_TEST_PASSWORD"].flatMap { $0.isEmpty ? nil : $0 }, "no BAR_TEST_PASSWORD")
        let userID = try XCTUnwrap(v["BAR_TEST_USER_ID"], "no BAR_TEST_USER_ID")
        XCTAssertTrue(SpringLobby.validUserID(userID), "BAR_TEST_USER_ID is not shaped as a user ID")
        return (name, password, userID)
    }

    func testSignInAndListRooms() async throws {
        let a = try account()
        let l = SpringLobby(options: .bar(userID: a.userID))
        let log = SpringLobbyTests.Log(l.events())
        let started = Date()
        let me = try await l.signIn(name: a.name, password: a.password)
        let signedIn = Date().timeIntervalSince(started)
        XCTAssertEqual(me.name, a.name)
        // s.battle.teams comes after LOGININFOEND; give the list time to settle.
        try await Task.sleep(nanoseconds: 6_000_000_000)
        let rooms = try await l.battles()
        let people = try await l.people()
        let d = await l.diagnostics()
        await l.signOut()

        func count(_ f: (BattleSummary) -> Bool) -> Int { rooms.filter(f).count }
        var engines: [String: Int] = [:]
        for r in rooms { engines[d.engines[r.id] ?? "?", default: 0] += 1 }
        var out = ["BAR live: signed in as \(me.name) in \(String(format: "%.1f", signedIn)) s",
                   "users online \(d.users) (bots \(d.bots), people listed \(people.filter(\.online).count))",
                   "rooms \(rooms.count): max players from s.battle.teams \(rooms.filter { d.teamsKnown.contains($0.id) }.count), "
                   + "player counts known \(count(\.playersKnown)), running \(count(\.inGame)), "
                   + "passworded \(count(\.passworded)), locked \(count(\.locked))",
                   "max players seen: " + Dictionary(grouping: rooms, by: \.maxPlayers).map { "\($0.key)x\($0.value.count)" }.sorted().joined(separator: " "),
                   "engines: " + engines.sorted { $0.value > $1.value }.map { "\($0.key) x\($0.value)" }.joined(separator: ", "),
                   "unhandled lines: " + d.unhandled.sorted { $0.value > $1.value }.map { "\($0.key) x\($0.value)" }.joined(separator: ", ")]
        for r in rooms.sorted(by: { $0.spectators > $1.spectators }).prefix(10) {
            out.append("  [\(r.id)] \(r.title) | \(r.map) | \(r.game) | \(d.engines[r.id] ?? "?") | max \(r.maxPlayers) "
                       + "| specs \(r.spectators) | \(r.inGame ? "running" : "lobby")\(r.passworded ? " | password" : "")")
        }
        let offline = log.all.contains { if case .connection(.offline) = $0 { return true }; return false }
        out.append("went offline during the run: \(offline)")
        print(out.joined(separator: "\n"))

        XCTAssertFalse(rooms.isEmpty, "no rooms arrived")
        XCTAssertFalse(offline)
    }
}
