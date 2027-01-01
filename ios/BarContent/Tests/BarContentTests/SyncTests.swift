@testable import BarContent
import Foundation
import XCTest

/// Serves a manifest and its files from memory, the way the content server does:
/// single `bytes=N-` ranges, 404 for anything not listed.
final class FakeServer: URLProtocol, @unchecked Sendable {
    struct Config {
        var files: [String: Data] = [:]
        /// Served in place of the real bytes; the manifest keeps the real hash.
        var corrupt: [String: Data] = [:]
        var manifestID = "m1"
        var honourRange = true
        /// Paths whose first N attempts fail with a dropped connection.
        var failFirst: [String: Int] = [:]
        var requests: [(path: String, range: String?)] = []
    }

    static let lock = NSLock()
    nonisolated(unsafe) static var config = Config()

    static func reset(_ files: [String: Data]) {
        lock.lock(); defer { lock.unlock() }
        config = Config(files: files)
    }

    static func with<T>(_ body: (inout Config) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(&config)
    }

    static func manifestData(_ c: Config) -> Data {
        let files = c.files.keys.sorted().map { p in
            ["path": p, "size": c.files[p]!.count, "sha256": sha(c.files[p]!)] as [String: Any]
        }
        return try! JSONSerialization.data(withJSONObject: ["format": 1, "id": c.manifestID, "files": files])
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "content.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let range = request.value(forHTTPHeaderField: "Range")
        enum Reply { case ok(Int, [String: String], Data), drop }
        let reply: Reply = FakeServer.with { c in
            if url.path == "/manifest.json" {
                return .ok(200, ["ETag": "\"\(c.manifestID)\""], FakeServer.manifestData(c))
            }
            let prefix = "/data/"
            guard url.path.hasPrefix(prefix) else { return .ok(404, [:], Data()) }
            let path = String(url.path.dropFirst(prefix.count))
            c.requests.append((path, range))
            if let n = c.failFirst[path], n > 0 {
                c.failFirst[path] = n - 1
                return .drop
            }
            guard let real = c.files[path] else { return .ok(404, [:], Data()) }
            let body = c.corrupt[path] ?? real
            if c.honourRange, let range, range.hasPrefix("bytes="), range.hasSuffix("-"),
               let start = Int(range.dropFirst(6).dropLast()) {
                guard start < body.count else { return .ok(416, [:], Data()) }
                return .ok(206, ["Content-Range": "bytes \(start)-\(body.count - 1)/\(body.count)"],
                           body.subdata(in: start..<body.count))
            }
            return .ok(200, [:], body)
        }
        switch reply {
        case .drop:
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .ok(let status, var headers, let body):
            headers["Content-Length"] = String(body.count)
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            // Several chunks, so the receiver appends more than once.
            var i = 0
            while i < body.count {
                let j = min(i + 4096, body.count)
                client?.urlProtocol(self, didLoad: body.subdata(in: i..<j))
                i = j
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

final class SyncTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("barcontent-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        FakeServer.reset([
            "packages/a.sdp": Data("package".utf8),
            "pool/00/one.gz": Data(repeating: 1, count: 10_000),
            "pool/01/two.gz": Data(repeating: 2, count: 20_000),
            "maps/small map.sd7": Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }),
            "pool/02/same.gz": Data(repeating: 1, count: 10_000),
        ])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func makeSync() -> ContentSync {
        var cfg = SyncConfiguration(manifestURL: URL(string: "https://content.test/manifest.json")!,
                                    contentDirectory: dir)
        cfg.concurrency = 3
        cfg.retries = 2
        let s = URLSessionConfiguration.ephemeral
        s.protocolClasses = [FakeServer.self]
        cfg.session = s
        return ContentSync(configuration: cfg)
    }

    func content(_ p: String) -> Data? { try? Data(contentsOf: dir.appendingPathComponent(p)) }

    func testFullSyncThenNoOp() async throws {
        let progress = ProgressLog()
        let r1 = try await makeSync().sync { progress.add($0) }
        XCTAssertFalse(r1.upToDate)
        XCTAssertEqual(r1.downloadedFiles, 5)
        XCTAssertEqual(r1.downloadedBytes, 140_007)
        for (p, d) in FakeServer.with({ $0.files }) { XCTAssertEqual(content(p), d, p) }
        XCTAssertEqual(progress.last?.phase, .done)
        XCTAssertEqual(progress.maxBytes, 140_007)
        let state = SyncState.load(from: dir.appendingPathComponent(".bar-sync/state.json"))
        XCTAssertEqual(state.completedID, "m1")
        XCTAssertEqual(state.files.count, 5)

        FakeServer.with { $0.requests = [] }
        let r2 = try await makeSync().sync()
        XCTAssertTrue(r2.upToDate)
        XCTAssertTrue(FakeServer.with { $0.requests.isEmpty })
    }

    func testFetchOneMap() async throws {
        let r = try await makeSync().fetch(paths: ["maps/small map.sd7", "maps/gone.sd7"])
        XCTAssertEqual(r.downloaded, 1)
        XCTAssertEqual(r.missing, ["maps/gone.sd7"])
        XCTAssertEqual(Set(FakeServer.with { $0.requests.map(\.path) }).filter { $0 != "manifest.json" }, ["maps/small map.sd7"])
        XCTAssertEqual(content("maps/small map.sd7"), FakeServer.with { $0.files["maps/small map.sd7"] })
        XCTAssertNil(content("pool/00/one.gz"))
        // Recorded, so a second fetch and the full sync do not download it again.
        FakeServer.with { $0.requests = [] }
        let again = try await makeSync().fetch(paths: ["maps/small map.sd7"])
        XCTAssertEqual(again.downloaded, 0)
        let full = try await makeSync().sync()
        XCTAssertEqual(full.downloadedFiles, 4)
    }

    func testChangedManifestFetchesOnlyTheDifferenceAndDeletesStale() async throws {
        _ = try await makeSync().sync()
        // A file outside every manifest directory must survive.
        try Data("mine".utf8).write(to: dir.appendingPathComponent("springsettings.cfg"))
        FakeServer.with { c in
            c.manifestID = "m2"
            c.files["pool/01/two.gz"] = Data(repeating: 9, count: 20_000)  // same size, new content
            c.files["pool/00/one.gz"] = nil
            c.files["pool/03/new.gz"] = Data("new".utf8)
            c.requests = []
        }
        let r = try await makeSync().sync()
        XCTAssertEqual(Set(FakeServer.with { $0.requests.map(\.path) }), ["pool/01/two.gz", "pool/03/new.gz"])
        XCTAssertEqual(r.downloadedFiles, 2)
        XCTAssertEqual(r.deletedFiles, 1)
        XCTAssertNil(content("pool/00/one.gz"))
        XCTAssertEqual(content("pool/01/two.gz"), Data(repeating: 9, count: 20_000))
        XCTAssertEqual(content("springsettings.cfg"), Data("mine".utf8))
    }

    func testFilesWithoutStateAreHashedNotDownloaded() async throws {
        _ = try await makeSync().sync()
        try FileManager.default.removeItem(at: dir.appendingPathComponent(".bar-sync"))
        // One local file has the right size but wrong bytes.
        try Data(repeating: 0, count: 20_000).write(to: dir.appendingPathComponent("pool/01/two.gz"))
        FakeServer.with { $0.requests = [] }
        let r = try await makeSync().sync()
        XCTAssertEqual(r.verifiedFiles, 4)
        XCTAssertEqual(FakeServer.with { $0.requests.map(\.path) }, ["pool/01/two.gz"])
        XCTAssertEqual(content("pool/01/two.gz"), Data(repeating: 2, count: 20_000))
    }

    func testResumesPartialWithRange() async throws {
        let map = "maps/small map.sd7"
        let full = FakeServer.with { $0.files[map]! }
        let sync = makeSync()
        // A partial left by a killed run.
        let partialDir = dir.appendingPathComponent(".bar-sync/partial")
        try FileManager.default.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let ph = SHA256File.hex(SHA256Hash(map)).prefix(12)
        try full.prefix(40_000).write(to: partialDir.appendingPathComponent("\(sha(full))-\(ph)"))
        _ = try await sync.sync()
        let mapReqs = FakeServer.with { $0.requests.filter { $0.path == map } }
        XCTAssertEqual(mapReqs.map(\.range), ["bytes=40000-"])
        XCTAssertEqual(content(map), full)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: partialDir.path), [])
    }

    func testServerIgnoringRangeStillWorks() async throws {
        let map = "maps/small map.sd7"
        let full = FakeServer.with { $0.files[map]! }
        FakeServer.with { $0.honourRange = false }
        let partialDir = dir.appendingPathComponent(".bar-sync/partial")
        try FileManager.default.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let ph = SHA256File.hex(SHA256Hash(map)).prefix(12)
        try full.prefix(40_000).write(to: partialDir.appendingPathComponent("\(sha(full))-\(ph)"))
        let progress = ProgressLog()
        _ = try await makeSync().sync { progress.add($0) }
        XCTAssertEqual(content(map), full)
        XCTAssertLessThanOrEqual(progress.maxBytes, 140_007)
    }

    func testHashMismatchFailsThatFileOnly() async throws {
        FakeServer.with { $0.corrupt["pool/00/one.gz"] = Data(repeating: 7, count: 10_000) }
        do {
            _ = try await makeSync().sync()
            XCTFail("expected failure")
        } catch SyncError.filesFailed(let f) {
            XCTAssertEqual(Array(f.keys), ["pool/00/one.gz"])
            XCTAssertTrue(f["pool/00/one.gz"]!.contains("sha256"), f["pool/00/one.gz"]!)
        }
        XCTAssertNil(content("pool/00/one.gz"))
        XCTAssertNotNil(content("pool/01/two.gz"))
        let state = SyncState.load(from: dir.appendingPathComponent(".bar-sync/state.json"))
        XCTAssertNil(state.completedID)
        XCTAssertEqual(state.files.count, 4)

        // Server fixed: the next run fetches only the bad file.
        FakeServer.with { $0.corrupt = [:]; $0.requests = [] }
        let r = try await makeSync().sync()
        XCTAssertEqual(FakeServer.with { $0.requests.map(\.path) }, ["pool/00/one.gz"])
        XCTAssertEqual(r.downloadedFiles, 1)
    }

    func testRetriesDroppedConnections() async throws {
        FakeServer.with { $0.failFirst["pool/01/two.gz"] = 2 }
        let r = try await makeSync().sync()
        XCTAssertEqual(r.downloadedFiles, 5)
        XCTAssertEqual(FakeServer.with { $0.requests.filter { $0.path == "pool/01/two.gz" }.count }, 3)
    }

    func testTouchOverlaysAreNeverFetchedAndRemoved() async throws {
        FakeServer.with { c in
            c.files["games/bar-test-1-abc-touch.sdz"] = Data("exact touch".utf8)
            c.files["games/bar-touch.sdz"] = Data("any touch".utf8)
            c.files["games/bar-test-1-abc-astc.sdz"] = Data("astc".utf8)
        }
        // One left on disk by an older app, after a sync that recorded it.
        _ = try await makeSync().sync()
        try Data("old".utf8).write(to: dir.appendingPathComponent("games/bar-test-1-abc-touch.sdz"))
        let r = try await makeSync().sync()
        XCTAssertTrue(r.upToDate)
        XCTAssertEqual(r.deletedFiles, 1)
        let paths = Set(FakeServer.with { $0.requests.map(\.path) })
        XCTAssertFalse(paths.contains("games/bar-touch.sdz"))
        XCTAssertFalse(paths.contains("games/bar-test-1-abc-touch.sdz"))
        XCTAssertEqual(content("games/bar-test-1-abc-astc.sdz"), Data("astc".utf8))
        XCTAssertNil(content("games/bar-test-1-abc-touch.sdz"))
        XCTAssertNil(content("games/bar-touch.sdz"))
        XCTAssertTrue(Manifest.isTouchOverlay(path: "games/BAR-X-Touch.sdz"))
        XCTAssertFalse(Manifest.isTouchOverlay(path: "maps/x-touch.sdz"))
        XCTAssertFalse(Manifest.isTouchOverlay(path: "games/bar-astc.sdz"))
    }

    func testCancelLeavesStateIncomplete() async throws {
        FakeServer.with { $0.failFirst["maps/small map.sd7"] = 100 }
        let sync = makeSync()
        let t = Task { try await sync.sync() }
        try await Task.sleep(nanoseconds: 300_000_000)
        t.cancel()
        do {
            _ = try await t.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
        }
        let state = SyncState.load(from: dir.appendingPathComponent(".bar-sync/state.json"))
        XCTAssertNil(state.completedID)
    }
}

import CryptoKit
func SHA256Hash(_ s: String) -> SHA256.Digest { SHA256.hash(data: Data(s.utf8)) }

final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [SyncProgress] = []
    func add(_ p: SyncProgress) { lock.lock(); all.append(p); lock.unlock() }
    var last: SyncProgress? { lock.lock(); defer { lock.unlock() }; return all.last }
    var maxBytes: Int64 { lock.lock(); defer { lock.unlock() }; return all.map(\.bytesDone).max() ?? 0 }
}
