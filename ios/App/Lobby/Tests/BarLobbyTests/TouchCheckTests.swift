import XCTest
@testable import BarLobby

/// Rooms not playable by touch: BAR's three mod options, as SPADS sends them through
/// Teiserver (every option of the game, keys lowercased, bools as 0 and 1).
final class TouchCheckTests: XCTestCase {
    /// SPADS's sendBattleSettings line for BAR's defaults, cut to what matters here.
    static func spadsTags(userWidgets: String = "1", unitControl: String = "1", anonymous: String = "disabled") -> String {
        ["game/startpostype=2", "game/hosttype=SPADS", "game/modoptions/maxunits=2000",
         "game/modoptions/allowuserwidgets=\(userWidgets)", "game/modoptions/allowunitcontrolwidgets=\(unitControl)",
         "game/modoptions/teamcolors_anonymous_mode=\(anonymous)", "game/modoptions/ranked_game=1",
         "game/mapoptions/waterlevel=0"].joined(separator: "\t")
    }

    func testCheck() {
        XCTAssertNil(TouchBlock.check([:]), "BAR's defaults allow touch")
        XCTAssertNil(TouchBlock.check(["allowuserwidgets": "1", "allowunitcontrolwidgets": "1",
                                       "teamcolors_anonymous_mode": "disabled", "ranked_game": "1"]))
        XCTAssertEqual(TouchBlock.check(["allowuserwidgets": "0", "allowunitcontrolwidgets": "1"]), .userWidgetsOff)
        XCTAssertEqual(TouchBlock.check(["allowunitcontrolwidgets": "0"]), .unitControlOff)
        XCTAssertEqual(TouchBlock.check(["allowunitcontrolwidgets": "false"]), .unitControlOff)
        XCTAssertEqual(TouchBlock.check(["allowunitcontrolwidgets": " 0 "]), .unitControlOff)
        XCTAssertNil(TouchBlock.check(["allowunitcontrolwidgets": "true"]))
        XCTAssertEqual(TouchBlock.check(["teamcolors_anonymous_mode": "global"]), .anonymousColours)
        XCTAssertEqual(TouchBlock.check(["teamcolors_anonymous_mode": "local"]), .anonymousColours)
        XCTAssertNil(TouchBlock.check(["teamcolors_anonymous_mode": "Disabled"]))
        XCTAssertNil(TouchBlock.check(["teamcolors_anonymous_mode": ""]))
        // User widgets off is the first reason given when several apply.
        XCTAssertEqual(TouchBlock.check(["allowuserwidgets": "0", "allowunitcontrolwidgets": "0",
                                         "teamcolors_anonymous_mode": "global"]), .userWidgetsOff)
        XCTAssertTrue(TouchBlock.unitControlOff.reason.contains("unit control"))
    }

    func testBattleAndSummary() {
        var b = Battle(id: 1, title: "t", founder: "h", bosses: [], map: "m", game: "g", engine: "e", maxPlayers: 16,
                       passworded: false, locked: false, inGame: false, users: [], bots: [],
                       modOptions: ["allowunitcontrolwidgets": "0"], startBoxes: [:])
        XCTAssertEqual(b.touchBlock, .unitControlOff)
        XCTAssertEqual(BattleSummary(b, founderName: "h", userName: { $0 }).touchBlock, .unitControlOff)
        b.modOptions["allowunitcontrolwidgets"] = "1"
        XCTAssertNil(BattleSummary(b, founderName: "h", userName: { $0 }).touchBlock)
    }

    /// Through SpringLobby on the fake Teiserver: SPADS's tags mark our room; the boss
    /// turning unit control back on clears it; after leaving, the room list keeps what
    /// the phone last saw (BAR sends script tags only to members).
    func testFromScriptTags() async throws {
        let t = SpringLobbyBarTests()
        let (f, l) = try t.fake()
        f.spadsRooms = true
        let log = SpringLobbyTests.Log(l.events())
        _ = try await l.signIn(name: "kestrel", password: "secret")
        _ = try await l.joinBattle(105, password: nil)
        f.push("SETSCRIPTTAGS " + Self.spadsTags())
        _ = await log.wait { _ in t.lastRoom(log)?.modOptions["allowunitcontrolwidgets"] == "1" }
        XCTAssertNil(t.lastRoom(log)?.touchBlock)

        f.push("SETSCRIPTTAGS game/modoptions/allowunitcontrolwidgets=0")
        _ = await log.wait { _ in t.lastRoom(log)?.touchBlock != nil }
        XCTAssertEqual(t.lastRoom(log)?.touchBlock, .unitControlOff)
        _ = await log.wait { _ in t.lastRooms(log).first { $0.id == 105 }?.touchBlock != nil }
        XCTAssertEqual(t.lastRooms(log).first { $0.id == 105 }?.touchBlock, .unitControlOff)

        try await l.setModOptions(["AllowUnitControlWidgets": "1"])
        _ = await log.wait { _ in t.lastRoom(log)?.touchBlock == nil }
        XCTAssertNil(t.lastRoom(log)?.touchBlock)

        f.push("SETSCRIPTTAGS game/modoptions/teamcolors_anonymous_mode=global")
        _ = await log.wait { _ in t.lastRoom(log)?.touchBlock != nil }
        XCTAssertEqual(t.lastRoom(log)?.touchBlock, .anonymousColours)

        try await l.leaveBattle()
        _ = await log.wait { if case .leftBattle = $0 { return true }; return false }
        _ = await log.wait { _ in t.lastRooms(log).first { $0.id == 105 }?.playersKnown == false }
        XCTAssertEqual(t.lastRooms(log).first { $0.id == 105 }?.touchBlock, .anonymousColours)
        XCTAssertNil(t.lastRooms(log).first { $0.id == 104 }?.touchBlock, "never joined: not known")
        await l.signOut()
    }
}
