import XCTest
@testable import BarLobby

/// Decodes the lobby data as a content server served it on 2026-11-30 (Fixtures/).
final class GameDataTests: XCTestCase {
    func fixtures() throws -> [String: Data] {
        let dir = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        var docs: [String: Data] = [:]
        for n in ["maps", "modoptions", "ais", "factions"] {
            docs[n] = try Data(contentsOf: dir.appendingPathComponent(n + ".json"))
        }
        docs["index.json"] = try Data(contentsOf: dir.appendingPathComponent("index.json"))
        return docs
    }

    func testDecodesEverything() throws {
        let client = GameDataClient(base: URL(string: "https://example.invalid/lobby/")!, cacheDir: nil)
        let data = try client.decode(try fixtures())
        XCTAssertEqual(data.maps.maps.count, 6)
        XCTAssertEqual(data.playableMaps.map(\.name).sorted(),
                       ["Fallendell_V4 Mobile", "Quicksilver Remake 1.24 Mobile", "Red Comet Remake 1.8 Mobile"])
        let rc = try XCTUnwrap(data.maps.maps.first { $0.hostMap })
        XCTAssertEqual(rc.sizeLabel, "12x8")
        XCTAssertEqual(rc.startBoxes?.count, 2)
        XCTAssertEqual(data.url(rc.images.thumb).absoluteString,
                       "https://example.invalid/lobby/img/maps/red_comet_remake_1.8_mobile-thumb.jpg")

        let mo = data.modOptions
        XCTAssertEqual(mo.option("maxunits")?.def, .number(2000))
        XCTAssertEqual(mo.option("deathmode")?.items?.count, 6)
        XCTAssertEqual(mo.defaults["maxunits"], "2000")
        XCTAssertEqual(mo.defaults["experimentallegionfaction"], "0")
        XCTAssertTrue(mo.option("experimentallegionfaction")?.experimental ?? false)
        XCTAssertTrue(mo.sections.contains { $0.key == "options_experimental" && $0.experimental })
        XCTAssertFalse(mo.visible(in: "options_main").isEmpty)

        XCTAssertEqual(data.ais.skirmish.first?.profiles.map(\.key), ["easy", "medium", "hard", "hard_aggressive"])
        let raptors = try XCTUnwrap(data.ais.lua.first { $0.name == "RaptorsAI" })
        XCTAssertEqual(raptors.ownAllyTeam, true)
        XCTAssertTrue(raptors.modoptions?.contains { $0.key == "raptor_difficulty" } ?? false)

        XCTAssertEqual(data.factions.factions.map(\.side), ["Armada", "Cortex", "Random", "Legion"])
        XCTAssertEqual(data.factions.factions.last?.needsModoptions, ["experimentallegionfaction": "1"])
    }

    func testScriptValues() {
        XCTAssertEqual(JSONValue.bool(true).scriptValue, "1")
        XCTAssertEqual(JSONValue.number(0.6).scriptValue, "0.6")
        XCTAssertEqual(JSONValue.number(3).scriptValue, "3")
    }

    /// Against an own content server, only with BAR_LOBBY_LIVE=1 and BAR_CONTENT_URL (its
    /// manifest URL, as in local.conf).
    func testLive() async throws {
        let env = ProcessInfo.processInfo.environment
        let manifest = env["BAR_CONTENT_URL"].flatMap(URL.init(string:))
        try XCTSkipUnless(env["BAR_LOBBY_LIVE"] == "1" && manifest != nil)
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("bar-lobby-test-\(UUID())")
        let client = GameDataClient(base: manifest!.deletingLastPathComponent().appendingPathComponent("lobby/"), cacheDir: cache)
        let data = try await client.load()
        XCTAssertFalse(data.playableMaps.isEmpty)
        let thumb = try await client.file(data.playableMaps[0].images.thumb)
        XCTAssertEqual(Array(thumb.prefix(2)), [0xFF, 0xD8])  // JPEG
        // Offline: the saved copy answers.
        let offline = GameDataClient(base: URL(string: "https://unreachable.invalid/lobby/")!, cacheDir: cache)
        let again = try await offline.load()
        XCTAssertEqual(again.index.id, data.index.id)
    }
}
