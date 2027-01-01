import XCTest
@testable import BarLobby

final class LocalLobbyTests: XCTestCase {
    func lobby(pace: Double = 0) -> LocalLobby {
        var o = LocalLobby.Options()
        o.pace = pace
        return LocalLobby(options: o)
    }

    func testSignInAndBattles() async throws {
        let l = lobby()
        do { _ = try await l.battles(); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .notSignedIn) }
        do { _ = try await l.signIn(name: "bad name", password: ""); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .badName) }
        _ = try await l.signIn(name: "maverick", password: "")
        let list = try await l.battles()
        XCTAssertEqual(list.map(\.founderName), ["BarHost1", "BarHost2", "BarHost4"])
        let b = try await l.joinBattle(1, password: nil)
        let me = try XCTUnwrap(b.user("me-maverick"))
        XCTAssertTrue(me.status.isPlayer)
        XCTAssertNotEqual(me.status.team, b.users[0].status.team)
        XCTAssertNotEqual(me.colour, b.users[0].colour)
        try await l.leaveBattle()
        let after = try await l.battles()
        XCTAssertEqual(after.first { $0.id == 1 }?.players, 2)  // sable and BARb1
    }

    func testHostBotsAndStart() async throws {
        let l = lobby()
        let events = l.events()
        _ = try await l.signIn(name: "maverick", password: "")
        let b = try await l.hostBattle(title: "test", password: nil)
        XCTAssertEqual(b.founder, "host-3")
        XCTAssertEqual(b.bosses, ["me-maverick"])
        do { try await l.start(); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .refused("A game needs two ally teams")) }
        let bot = try await l.addBot(shortName: "BARb", version: "stable", options: ["profile": "hard"],
                                     status: BattleStatus(team: 1, allyTeam: 1, side: 1))
        XCTAssertEqual(bot.name, "BARb1")
        try await l.setModOptions(["maxunits": "500"])
        try await l.setMyStatus(BattleStatus(ready: true), colour: nil)
        try await l.start()
        var launch: GameLaunch?
        for await e in events {
            if case .gameStarting(let g) = e { launch = g; break }
        }
        XCTAssertEqual(launch?.playerName, "maverick")
        XCTAssertEqual(launch?.port, 8452)
        XCTAssertEqual(launch?.spectator, false)
    }

    func testRejoinOnlyWhileTheRoomPlays() async throws {
        let l = lobby()
        let events = l.events()
        _ = try await l.signIn(name: "maverick", password: "")
        _ = try await l.joinBattle(1, password: nil)
        do { try await l.rejoinGame(); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("No game is running in this room"))
        }
        _ = try await l.joinBattle(3, password: nil)
        try await l.rejoinGame()
        var launch: GameLaunch?
        for await e in events {
            if case .gameStarting(let g) = e { launch = g; break }
        }
        XCTAssertEqual(launch?.playerName, "maverick")
        XCTAssertEqual(launch?.port, 8452)
    }

    func testOnlyBossAsksTheAutohost() async throws {
        let l = lobby()
        _ = try await l.signIn(name: "maverick", password: "")
        _ = try await l.joinBattle(1, password: nil)
        do { try await l.setMap("x"); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .notBoss) }
        do { try await l.start(); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .notBoss) }
        do { try await l.removeBot(name: "BARb1"); XCTFail() } catch { XCTAssertEqual(error as? LobbyError, .notBoss) }
    }

    func testMadeUpPlayersAct() async throws {
        let l = lobby(pace: 0.05)
        let events = l.events()
        _ = try await l.signIn(name: "maverick", password: "")
        let b = try await l.hostBattle(title: "test", password: nil)
        var sawHello = false, sawReady = false
        for await e in events {
            if case .chat(let m) = e, m.text == "gl hf" { sawHello = true }
            if case .battle(let x) = e, x.user("u-apex")?.status.ready == true { sawReady = true }
            if sawHello && sawReady { break }
        }
        let now = try await l.battles().first { $0.id == b.id }
        XCTAssertEqual(now?.players, 2)
        let chat = try await l.history(.battle(b.id))
        XCTAssertTrue(chat.contains { $0.isSystem && $0.text == "apex joined" })
    }

    func testFriendsPartiesInvites() async throws {
        let l = lobby()
        let events = l.events()
        _ = try await l.signIn(name: "maverick", password: "")
        try await l.answerFriend("u-juno", accept: true)
        let friends = try await l.friends()
        XCTAssertEqual(friends.filter { $0.status == .friend }.map(\.user.name), ["apex", "flint", "juno", "kilo", "nova", "sable", "titan"])
        let party = try await l.createParty()
        XCTAssertEqual(party.members.map(\.name), ["maverick"])
        await l.receiveInvite(from: "sable", toBattle: 1)
        var inviteID: String?
        for await e in events { if case .invite(let i) = e { inviteID = i.id; break } }
        try await l.answerInvite(try XCTUnwrap(inviteID), accept: true)
        let b = try await l.joinBattle(1, password: nil)  // already in: returns it
        XCTAssertNotNil(b.user("me-maverick"))
    }

    func testPeopleAndPresence() async throws {
        let l = lobby()
        _ = try await l.signIn(name: "maverick", password: "")
        let people = try await l.people()
        XCTAssertFalse(people.contains { $0.isBot })
        let byName = Dictionary(uniqueKeysWithValues: people.map { ($0.name, $0) })
        XCTAssertEqual(byName["sable"]?.presence, .inRoom(1))
        XCTAssertEqual(byName["nova"]?.presence, .playing(3))
        XCTAssertEqual(byName["kilo"]?.presence, .away)
        XCTAssertEqual(byName["flint"]?.presence, .offline)
        XCTAssertEqual(byName["delta"]?.isPC, true)
        do { try await l.invite("u-flint", to: .battle(1)); XCTFail() } catch {
            XCTAssertEqual(error as? LobbyError, .refused("flint is offline"))
        }
    }

    func testPartyFollowsLeader() async throws {
        let l = lobby(pace: 0.05)
        let events = l.events()
        _ = try await l.signIn(name: "maverick", password: "")
        await l.receivePartyInvite(from: "apex")
        var follow: Invite?
        for await e in events {
            if case .invite(let i) = e {
                if case .party = i.target { try await l.answerInvite(i.id, accept: true) }
                if i.follow { follow = i; break }
            }
        }
        let f = try XCTUnwrap(follow)
        XCTAssertEqual(f.from.name, "apex")
        try await l.answerInvite(f.id, accept: true)
        guard case .battle(let bid) = f.target else { return XCTFail() }
        let b = try await l.joinBattle(bid, password: nil)
        XCTAssertNotNil(b.user("u-apex"))
        XCTAssertNotNil(b.user("me-maverick"))
    }

    func testLeaderTakesPartyAlong() async throws {
        let l = lobby(pace: 0.05)
        let events = l.events()
        _ = try await l.signIn(name: "maverick", password: "")
        let p = try await l.createParty()
        try await l.invite("u-juno", to: .party(p.id))
        for await e in events { if case .party(let x) = e, x?.members.count == 2 { break } }
        let b = try await l.joinBattle(1, password: nil)
        for await e in events { if case .battle(let x) = e, x.id == b.id, x.user("u-juno") != nil { break } }
        let chat = try await l.history(.party(p.id))
        XCTAssertEqual(chat.filter(\.isSystem).map(\.text), ["maverick made a party", "juno joined the party"])
    }
}
