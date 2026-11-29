import CryptoKit
@testable import BarContent
import XCTest

func sha(_ d: Data) -> String { SHA256File.hex(SHA256.hash(data: d)) }

final class ManifestTests: XCTestCase {
    func testDecodesServerFormat() throws {
        let json = """
        {"format": 1, "id": "abc", "generated": "2026-11-29T04:11:02Z", "engine": "recoil_2026.09.03",
         "game": "Beyond All Reason test", "map": "Red Comet Remake 1.8", "maps": ["red_comet_remake_1.8.sd7"],
         "total_size": 3,
         "files": [{"path": "pool/00/x.gz", "size": 3, "sha256": "\(sha(Data("abc".utf8)))"}]}
        """
        let m = try Manifest.decode(Data(json.utf8))
        XCTAssertEqual(m.id, "abc")
        XCTAssertEqual(m.totalSize, 3)
        XCTAssertEqual(m.files.first?.path, "pool/00/x.gz")
        XCTAssertEqual(m.topLevels, ["pool"])
    }

    func testRejectsUnsafePaths() {
        for p in ["", "/etc/passwd", "../x", "pool/../../x", "pool//x", "pool/./x", ".bar-sync/state.json",
                  "a\\b", "pool/x/"] {
            XCTAssertFalse(Manifest.isSafe(path: p), p)
        }
        for p in ["pool/00/x.gz", "maps/red comet.sd7", "rapid/repos.springrts.com/byar/versions.gz", "a"] {
            XCTAssertTrue(Manifest.isSafe(path: p), p)
        }
        let m = Manifest(id: "x", files: [.init(path: "../evil", size: 1, sha256: String(repeating: "0", count: 64))])
        XCTAssertThrowsError(try m.validate()) { XCTAssertEqual($0 as? ManifestError, .badPath("../evil")) }
    }

    func testRejectsDuplicatesBadHashesAndFormat() {
        let h = String(repeating: "a", count: 64)
        XCTAssertThrowsError(try Manifest(id: "x", files: [.init(path: "a", size: 1, sha256: h),
                                                           .init(path: "a", size: 1, sha256: h)]).validate())
        XCTAssertThrowsError(try Manifest(id: "x", files: [.init(path: "a", size: 1, sha256: "ABC")]).validate())
        XCTAssertThrowsError(try Manifest(id: "x", files: [.init(path: "a", size: 1, sha256: h.uppercased())]).validate())
        XCTAssertThrowsError(try Manifest(format: 2, id: "x", files: []).validate())
    }

    func testFileHash() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let empty = dir.appendingPathComponent("empty")
        try Data().write(to: empty)
        XCTAssertEqual(try SHA256File.hex(of: empty), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        let abc = dir.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: abc)
        XCTAssertEqual(try SHA256File.hex(of: abc), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        // Larger than one read chunk.
        let big = Data((0..<(3 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let bigURL = dir.appendingPathComponent("big")
        try big.write(to: bigURL)
        XCTAssertEqual(try SHA256File.hex(of: bigURL), sha(big))
    }
}

final class PlannerTests: XCTestCase {
    let h1 = String(repeating: "1", count: 64)
    let h2 = String(repeating: "2", count: 64)

    func testPlan() {
        let m = Manifest(id: "new", files: [
            .init(path: "pool/missing", size: 10, sha256: h1),
            .init(path: "pool/wrongsize", size: 10, sha256: h1),
            .init(path: "pool/trusted", size: 10, sha256: h1),
            .init(path: "pool/changed", size: 10, sha256: h1),
            .init(path: "pool/touched", size: 10, sha256: h1),
            .init(path: "pool/unknown", size: 10, sha256: h1),
        ])
        let local: [String: LocalFile] = [
            "pool/wrongsize": .init(size: 9, mtime: 1),
            "pool/trusted": .init(size: 10, mtime: 1),
            "pool/changed": .init(size: 10, mtime: 1),
            "pool/touched": .init(size: 10, mtime: 2),
            "pool/unknown": .init(size: 10, mtime: 1),
            "pool/stale": .init(size: 5, mtime: 1),
        ]
        let state = SyncState(completedID: "old", files: [
            "pool/trusted": .init(size: 10, sha256: h1, mtime: 1),
            "pool/changed": .init(size: 10, sha256: h2, mtime: 1),
            "pool/touched": .init(size: 10, sha256: h1, mtime: 1),
        ])
        let p = Planner.plan(manifest: m, state: state, local: local)
        XCTAssertEqual(p.download.map(\.path), ["pool/missing", "pool/wrongsize", "pool/changed"])
        XCTAssertEqual(p.keep.map(\.path), ["pool/trusted"])
        XCTAssertEqual(p.verify.map(\.path), ["pool/touched", "pool/unknown"])
        XCTAssertEqual(p.delete, ["pool/stale"])
        XCTAssertEqual(p.downloadBytes, 30)
    }

    func testQuickCheck() {
        let m = Manifest(id: "a", files: [.init(path: "p/x", size: 3, sha256: h1)])
        let present: (String) -> LocalFile? = { _ in .init(size: 3, mtime: 0) }
        XCTAssertTrue(Planner.isComplete(manifest: m, state: SyncState(completedID: "a"), stat: present))
        XCTAssertFalse(Planner.isComplete(manifest: m, state: SyncState(completedID: "b"), stat: present))
        XCTAssertFalse(Planner.isComplete(manifest: m, state: SyncState(), stat: present))
        XCTAssertFalse(Planner.isComplete(manifest: m, state: SyncState(completedID: "a"), stat: { _ in nil }))
        XCTAssertFalse(Planner.isComplete(manifest: m, state: SyncState(completedID: "a"),
                                          stat: { _ in .init(size: 2, mtime: 0) }))
    }

    func testStateRoundTripsMtimeExactly() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = SyncState(completedID: "z", files: ["a": .init(size: 1, sha256: h1, mtime: 1764389462.123456789)])
        try s.save(to: url)
        XCTAssertEqual(SyncState.load(from: url), s)
        try Data("garbage".utf8).write(to: url)
        XCTAssertEqual(SyncState.load(from: url), SyncState())
    }
}
