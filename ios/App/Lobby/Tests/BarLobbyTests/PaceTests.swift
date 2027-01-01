import XCTest
@testable import BarLobby

/// The rooms list's warning and its "Fits a phone" filter are one rule: a room passes the
/// filter only when it shows no warning (and the phone can go into it).
final class PaceTests: XCTestCase {
    /// A room as BAR's lobby sends it to a client: no player count, no unit cap.
    private func bar(_ id: Int, size: Int?, teams: Int?, max: Int = 16, map: String = "Supreme Isthmus v1.8",
                     ranked: Bool = true, passworded: Bool = false, locked: Bool = false, inGame: Bool = false,
                     unitCap: Int? = nil) -> BattleSummary {
        BattleSummary(id: BattleID(id), title: "Room \(id)", founderName: "[teh]host\(id)", map: map,
                      game: "Beyond All Reason test-32368", players: 0, maxPlayers: max, spectators: 0,
                      passworded: passworded, locked: locked, inGame: inGame, ranked: ranked, unitCap: unitCap,
                      playersKnown: false, teamSize: size, teamCount: teams)
    }

    private func barFits(_ s: BattleSummary, tier: String, pve: Bool = false, mapSize: (x: Int, z: Int)? = nil) -> Bool {
        Pace.fitsPhone(s, pve: pve, unitCap: s.unitCap, mapSize: mapSize, tier: tier, official: true, phoneMaps: ["Tiny"])
    }
    private func barWarning(_ s: BattleSummary, tier: String, pve: Bool = false, mapSize: (x: Int, z: Int)? = nil) -> String? {
        Pace.warning(s, pve: pve, unitCap: s.unitCap, mapSize: mapSize, tier: tier, capUnknownIsDefault: false)
    }

    func testBarRoomsJudgedByTeamLayout() {
        // 1v1 to 8v8 in rooms of size 16: judged at team size times teams, not at 16.
        for size in 1...8 {
            let s = bar(size, size: size, teams: 2)
            XCTAssertEqual(Pace.listPlayers(s, pve: false), 2 * size)
            for tier in ["low", "medium", "high"] {
                let ok = 2 * size <= Pace.limits(tier: tier).players
                XCTAssertEqual(barWarning(s, tier: tier) == nil, ok, "\(size)v\(size) on \(tier)")
                XCTAssertEqual(barFits(s, tier: tier), ok, "\(size)v\(size) on \(tier)")
            }
        }
        // FFA: team size 1, n teams.
        XCTAssertTrue(barFits(bar(20, size: 1, teams: 4), tier: "low"))
        XCTAssertFalse(barFits(bar(21, size: 1, teams: 8), tier: "medium"))
        // The layout never counts above the room's size.
        XCTAssertEqual(Pace.listPlayers(bar(22, size: 8, teams: 2, max: 6), pve: false), 6)
    }

    func testBarRoomWithNoLayoutOrPvEIsJudgedAtItsSize() {
        XCTAssertEqual(Pace.listPlayers(bar(1, size: nil, teams: nil, max: 6), pve: false), 6)
        XCTAssertFalse(barFits(bar(2, size: nil, teams: nil, max: 16), tier: "high"))
        XCTAssertTrue(barFits(bar(3, size: nil, teams: nil, max: 4), tier: "low"))
        XCTAssertEqual(Pace.listPlayers(bar(4, size: 1, teams: 2, max: 6), pve: true), 6)
    }

    func testBarRankedRunningAndUnknownMapsFit() {
        // Ranked, running, and a BAR map outside the own server's game data: no warning, so it fits.
        let s = bar(1, size: 2, teams: 2, map: "Not In Our Data", ranked: true, inGame: true)
        XCTAssertNil(barWarning(s, tier: "medium"))
        XCTAssertTrue(barFits(s, tier: "medium"))
    }

    func testBarUnknownCapIsNotJudgedButAKnownOneIs() {
        XCTAssertTrue(barFits(bar(1, size: 2, teams: 2), tier: "low"))
        let capped = bar(2, size: 2, teams: 2, unitCap: 2000)
        XCTAssertEqual(barWarning(capped, tier: "low"), "4 x 2000 units")
        XCTAssertFalse(barFits(capped, tier: "low"))
    }

    func testBarLockedAndPasswordedRoomsDoNotFit() {
        XCTAssertFalse(barFits(bar(1, size: 1, teams: 2, locked: true), tier: "high"))
        XCTAssertFalse(barFits(bar(2, size: 1, teams: 2, passworded: true), tier: "high"))
    }

    func testBigKnownMapWarnsAndDoesNotFit() {
        let s = bar(1, size: 1, teams: 2)
        XCTAssertEqual(barWarning(s, tier: "high", mapSize: (20, 20)), "20x20 map")
        XCTAssertFalse(barFits(s, tier: "high", mapSize: (20, 20)))
        XCTAssertTrue(barFits(s, tier: "high", mapSize: (16, 16)))
    }

    func testFilterNeverPassesAWarnedRoom() {
        // Every BAR-like room: fits implies no warning, on every tier.
        var id = 0
        for size in [nil, 1, 2, 3, 4, 5, 6, 7, 8] as [Int?] {
            for teams in [nil, 2, 3, 4] as [Int?] {
                for max in [2, 4, 6, 8, 16] {
                    for cap in [nil, 500, 2000] as [Int?] {
                        for inGame in [false, true] {
                            id += 1
                            let s = bar(id, size: size, teams: teams, max: max, inGame: inGame, unitCap: cap)
                            for tier in ["low", "medium", "high"] where barFits(s, tier: tier) {
                                XCTAssertNil(barWarning(s, tier: tier))
                            }
                        }
                    }
                }
            }
        }
    }

    func testOwnServerRuleUnchanged() {
        func own(players: Int, max: Int = 8, ranked: Bool = false, cap: Int? = nil, map: String = "Tiny") -> BattleSummary {
            BattleSummary(id: 1, title: "t", founderName: "f", map: map, game: "g", players: players, maxPlayers: max,
                          spectators: 0, passworded: true, locked: false, inGame: false, ranked: ranked, unitCap: cap)
        }
        func fits(_ s: BattleSummary, maps: Set<String>? = ["Tiny"]) -> Bool {
            Pace.fitsPhone(s, pve: false, unitCap: s.unitCap, mapSize: nil, tier: "high", official: false, phoneMaps: maps)
        }
        XCTAssertTrue(fits(own(players: 2)))
        XCTAssertFalse(fits(own(players: 2, ranked: true)))
        XCTAssertFalse(fits(own(players: 2, max: 10)))
        XCTAssertTrue(fits(own(players: 2, cap: 1000)))
        XCTAssertFalse(fits(own(players: 2, cap: 1500)))
        XCTAssertFalse(fits(own(players: 2, map: "Big")))
        XCTAssertTrue(fits(own(players: 2, map: "Big"), maps: nil))
        // On an own server counts are known, and an unset cap means BAR's default 2000.
        XCTAssertEqual(Pace.warning(own(players: 4), pve: false, unitCap: nil, mapSize: nil, tier: "low"), "4 x 2000 units")
        XCTAssertFalse(Pace.fitsPhone(own(players: 4), pve: false, unitCap: nil, mapSize: nil, tier: "low",
                                      official: false, phoneMaps: ["Tiny"]))
    }
}

final class CatchUpTests: XCTestCase {
    /// The estimates in docs/lobby-client.md (Watching a running game).
    func testEstimates() throws {
        let duel10 = try XCTUnwrap(CatchUp.seconds(gameAge: 600, kind: .duel))
        XCTAssertEqual(duel10, 27, accuracy: 3)
        let team5 = try XCTUnwrap(CatchUp.seconds(gameAge: 300, kind: .team))
        XCTAssertEqual(team5, 27, accuracy: 3)
        let team20 = try XCTUnwrap(CatchUp.seconds(gameAge: 1_200, kind: .team))
        XCTAssertEqual(team20 / 60, 10, accuracy: 1.5)
        XCTAssertNil(CatchUp.seconds(gameAge: 1_800, kind: .pve))
        XCTAssertEqual(CatchUp.kind(maxPlayers: 2, pve: false), .duel)
        XCTAssertEqual(CatchUp.kind(maxPlayers: 16, pve: false), .team)
        XCTAssertEqual(CatchUp.kind(maxPlayers: 2, pve: true), .pve)
    }

    func testWarning() {
        XCTAssertNil(CatchUp.warning(gameAge: 300, kind: .duel))
        XCTAssertEqual(CatchUp.warning(gameAge: 1_200, kind: .duel), "Catching up takes about 2 min")
        XCTAssertEqual(CatchUp.warning(gameAge: 3_600, kind: .pve), "Too far along for a phone to catch up")
        XCTAssertEqual(CatchUp.warning(gameAge: nil, kind: .team), "Started before you came: catching up can take minutes")
    }
}
