import CAstc
@testable import BarContent
import XCTest

final class AstcTests: XCTestCase {
    private func dir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("astc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }

    func testZipWriterRoundTrip() throws {
        let url = try dir().appendingPathComponent("a.sdz")
        let z = try ZipWriter(url: url)
        let big = Data(repeating: 7, count: 100_000)
        try z.add("modinfo.lua", Data("return {}".utf8))
        try z.add("maps/x.dds", big)
        try z.add("empty", Data())
        try z.finish()
        let r = try ZipFile(url: url)
        XCTAssertEqual(r.entries.map(\.path), ["modinfo.lua", "maps/x.dds", "empty"])
        XCTAssertEqual(try r.read(r.entries[1]), big)
        XCTAssertEqual(r.entries[1].method, 8)
        // The stock reader agrees.
        let s = try ZipArchive(contentsOf: url)
        XCTAssertEqual(try s.read(s.entries[0]), Data("return {}".utf8))
        // CRC-32 as zip uses it.
        XCTAssertEqual(Data("123456789".utf8).withUnsafeBytes { bar_crc32(0, $0.baseAddress, $0.count) }, 0xCBF43926)
    }

    func testMapName() {
        let info = "local mapinfo = {\n\tname = \"Red Comet Remake\",\n\tversion = \"1.8\",\n\tmapfile = \"maps/rc.smf\",\n}"
        XCTAssertEqual(AstcOverlays.mapName(info), "Red Comet Remake 1.8")
        XCTAssertEqual(AstcOverlays.luaString(info, "mapfile"), "maps/rc.smf")
        XCTAssertEqual(AstcOverlays.mapName("name = \"Fallendell_V4\"\nversion = \"V4\""), "Fallendell_V4")
        XCTAssertEqual(AstcOverlays.asciiLower("Maps/ÉX.DDS"), "maps/Éx.dds")
    }

    /// A 2D DXT1 texture converts; anything else is skipped.
    func testConvertSkipsNonDXT() throws {
        var dds = Data(count: 128)
        dds.replaceSubrange(0..<4, with: Data("DDS ".utf8))
        func w(_ at: Int, _ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { dds.replaceSubrange(at..<(at + 4), with: $0) } }
        w(4, 124); w(12, 8); w(16, 8); w(28, 1); w(80, 4)
        dds.replaceSubrange(84..<88, with: Data("DXT1".utf8))
        dds.append(Data(repeating: 0x55, count: 4 * 8))
        var out: UnsafeMutablePointer<UInt8>?
        var size = 0
        let rc = dds.withUnsafeBytes { ddsastc_convert($0.bindMemory(to: UInt8.self).baseAddress, $0.count, 1, 1, 1, 1, &out, &size) }
        XCTAssertEqual(rc, 0)
        // 8x8: levels 8, 4, 2, 1 at 16 bytes a 4x4 block.
        XCTAssertEqual(size, 128 + 64 + 16 + 16 + 16)
        free(out)
        w(80, 0)
        let skip = dds.withUnsafeBytes { ddsastc_convert($0.bindMemory(to: UInt8.self).baseAddress, $0.count, 1, 1, 1, 1, &out, &size) }
        XCTAssertEqual(skip, 2)
    }

    /// A game waits for BAR's textures and its own map's, never another map's; a map a
    /// content server covers, or one already converted, holds nothing up.
    func testPendingJobsForMap() throws {
        let root = try dir()
        let write = root.appendingPathComponent("write", isDirectory: true)
        let other = root.appendingPathComponent("content", isDirectory: true)
        let maps = write.appendingPathComponent("maps", isDirectory: true)
        try FileManager.default.createDirectory(at: maps, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other.appendingPathComponent("games"), withIntermediateDirectories: true)
        let a = maps.appendingPathComponent("Alpha_v1.sd7"), b = maps.appendingPathComponent("beta.sdz")
        try Data("a".utf8).write(to: a)
        try Data("b".utf8).write(to: b)
        let cfg = AstcConfiguration(writeDirectory: write, otherDataDirectories: [other])
        let astc = AstcOverlays(configuration: cfg)
        // No BAR package on the phone, so no game job.
        XCTAssertEqual(astc.pendingJobs(forMap: a), [.map(a)])
        XCTAssertEqual(astc.pendingJobs(forMap: nil), [])
        XCTAssertEqual(Set(astc.pendingJobs().map(\.description)), ["map Alpha_v1.sd7", "map beta.sdz"])

        // The content server has Alpha's overlay.
        try Data().write(to: other.appendingPathComponent("games/alpha_v1_astc.sdz"))
        XCTAssertEqual(astc.pendingJobs(forMap: a), [])
        XCTAssertEqual(astc.pendingJobs(forMap: b), [.map(b)])

        // beta was converted and needed no overlay (state written by an earlier run).
        let attrs = try FileManager.default.attributesOfItem(atPath: b.path)
        let size = (attrs[.size] as! NSNumber).int64Value
        let mtime = Int64((attrs[.modificationDate] as! Date).timeIntervalSince1970)
        try FileManager.default.createDirectory(at: cfg.stateDirectory, withIntermediateDirectories: true)
        let state = "{\"skipped\":[],\"maps\":{\"beta.sdz\":{\"size\":\(size),\"mtime\":\(mtime)}}}"
        try Data(state.utf8).write(to: cfg.stateDirectory.appendingPathComponent("state.json"))
        XCTAssertEqual(AstcOverlays(configuration: cfg).pendingJobs(forMap: b), [])
    }
}
