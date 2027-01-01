@testable import BarContent
import Compression
import CryptoKit
import XCTest

func md5(_ d: Data) -> String { SHA256File.hex(Insecure.MD5.hash(data: d)) }

/// Gzip as rapid serves it: a plain header, raw DEFLATE, and a trailer the reader skips.
func gzipped(_ d: Data) -> Data {
    let cap = d.count + 1024
    let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: cap)
    defer { dst.deallocate() }
    let n = d.withUnsafeBytes { src in
        compression_encode_buffer(dst, cap, src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
    }
    var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3])
    out.append(dst, count: n)
    out.append(Data(count: 8))
    return out
}

/// One `.sdp` record.
func sdpRecord(_ name: String, _ contents: Data) -> Data {
    var d = Data([UInt8(name.utf8.count)])
    d.append(Data(name.utf8))
    d.append(Data(Insecure.MD5.hash(data: contents)))
    d.append(Data([0xde, 0xad, 0xbe, 0xef]))
    let n = UInt32(contents.count)
    d.append(Data([UInt8(n >> 24), UInt8(n >> 16 & 0xff), UInt8(n >> 8 & 0xff), UInt8(n & 0xff)]))
    return d
}

final class RapidTests: XCTestCase {
    func testVersionsLines() {
        let text = """
        byar:test,06fe12715583d9b4d0c4537b04ea46f3,,Beyond All Reason test-32368-452d1d6
        byar:git:452d1d62dd1d8ef04704648e0e895fc758ce673e,06fe12715583d9b4d0c4537b04ea46f3,,Beyond All Reason test-32368-452d1d6
        byar:bad,nothex,,Broken
        short,line
        mod:x,ABCDEF0123456789abcdef0123456789,dep one|dep two,Name, with a comma\r
        """
        let v = Rapid.parseVersions(text)
        XCTAssertEqual(v.count, 3)
        XCTAssertEqual(v[0], .init(tag: "byar:test", hash: "06fe12715583d9b4d0c4537b04ea46f3", depends: [],
                                   name: "Beyond All Reason test-32368-452d1d6"))
        XCTAssertEqual(v[2].depends, ["dep one", "dep two"])
        XCTAssertEqual(v[2].hash, "abcdef0123456789abcdef0123456789")
        XCTAssertEqual(v[2].name, "Name, with a comma")
        XCTAssertEqual(Rapid.find("Beyond All Reason test-32368-452d1d6", in: v)?.tag, "byar:test")
        XCTAssertNil(Rapid.find("Beyond All Reason test-32368", in: v))
    }

    func testSdpAndPoolPaths() throws {
        let modinfo = Data("return { name = 'Beyond All Reason' }".utf8)
        var raw = sdpRecord("modinfo.lua", modinfo)
        raw.append(sdpRecord("music/placeholder.txt", Data()))
        let e = try Rapid.parseSdp(raw)
        XCTAssertEqual(e.count, 2)
        XCTAssertEqual(e[0].name, "modinfo.lua")
        XCTAssertEqual(e[0].md5, md5(modinfo))
        XCTAssertEqual(e[0].crc32, 0xdeadbeef)
        XCTAssertEqual(e[0].size, UInt32(modinfo.count))
        XCTAssertEqual(e[1].md5, "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(Rapid.poolPath("7d04aa429967f23eb8fc593032c0ae2b"), "pool/7d/04aa429967f23eb8fc593032c0ae2b.gz")
        XCTAssertThrowsError(try Rapid.parseSdp(raw.dropLast(3))) {
            XCTAssertEqual($0 as? Rapid.ParseError, .badSdp(offset: 36))
        }
    }

    func testGzipRealFileAndLarge() throws {
        // `gzip` from Python with a file name in the header (FNAME).
        let real = Data(base64Encoded: "H4sICAAAAAAC/2hlbGxvLnR4dADLSM3JyVcoSizITOHKwMEGAIovN0ckAAAA")!
        XCTAssertEqual(try Gzip.decompress(real), Data(String(repeating: "hello rapid\n", count: 3).utf8))
        XCTAssertThrowsError(try Gzip.decompress(Data("plain".utf8))) { XCTAssertEqual($0 as? GzipError, .notGzip) }
        XCTAssertThrowsError(try Gzip.decompress(real.prefix(20))) { XCTAssertNotNil($0 as? GzipError) }

        // Several MB across many read and output chunks.
        let big = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 9)) })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gz-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try gzipped(big).write(to: url)
        let r = try Gzip.contentsMD5(of: url)
        XCTAssertEqual(r.md5, md5(big))
        XCTAssertEqual(r.size, Int64(big.count))
        try gzipped(Data()).write(to: url)
        XCTAssertEqual(try Gzip.contentsMD5(of: url).md5, "d41d8cd98f00b204e9800998ecf8427e")
    }

    func testPlanSharesThePool() throws {
        let e = [Rapid.Entry(name: "a", md5: "aa", crc32: 0, size: 100),
                 Rapid.Entry(name: "a copy", md5: "aa", crc32: 0, size: 100),
                 Rapid.Entry(name: "b", md5: "bb", crc32: 0, size: 1000),
                 Rapid.Entry(name: "c", md5: "cc", crc32: 0, size: 10_000),
                 Rapid.Entry(name: "d", md5: "dd", crc32: 0, size: 200)]
        let other = URL(fileURLWithPath: "/content/pool/bb.gz")
        let p = Rapid.plan(e, present: { $0 == "aa" }, elsewhere: { $0 == "bb" ? other : nil })
        XCTAssertEqual(p.present, ["aa"])
        XCTAssertEqual(p.link, ["bb": other])
        XCTAssertEqual(p.fetch, ["cc", "dd"])
        XCTAssertEqual(p.fetchRawBytes, 10_200)
        XCTAssertEqual(p.estimatedBytes, 10_200 * 65 / 100 + 2 * 256)
    }

    func testMirrorPick() throws {
        let body = Data("""
        [{"filename":"red_comet_remake_1.8.sd7","springname":"Red Comet Remake 1.8","md5":"97cd4ed793d9c6e1b1ade9c67d8a5b95",
          "category":"map","path":"maps","tags":[],"size":36616210,"timestamp":"2022-11-17T10:40:42.994",
          "mirrors":["https://files-cdn.beyondallreason.dev/file/97cd4ed793d9c6e1b1ade9c67d8a5b95/red_comet_remake_1.8.sd7"]}]
        """.utf8)
        let f = try XCTUnwrap(MirrorFile.pick("Red Comet Remake 1.8", from: body))
        XCTAssertEqual(f.size, 36_616_210)
        XCTAssertTrue(f.safeFilename)
        XCTAssertEqual(try MirrorFile.pick("red comet remake 1.8", from: body)?.filename, "red_comet_remake_1.8.sd7")
        XCTAssertNil(try MirrorFile.pick("Red Comet", from: body))
        XCTAssertNil(try MirrorFile.pick("x", from: Data("[]".utf8)))
        var bad = f
        bad.filename = "../evil.sd7"
        XCTAssertFalse(bad.safeFilename)
    }
}

/// BAR's rapid CDN and file search from memory, with single `bytes=N-` ranges.
final class MirrorServer: URLProtocol, @unchecked Sendable {
    struct Config {
        var files: [String: Data] = [:]
        var corrupt: [String: Data] = [:]
        var requests: [String] = []
    }

    static let lock = NSLock()
    nonisolated(unsafe) static var config = Config()

    static func with<T>(_ body: (inout Config) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(&config)
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "bar.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let range = request.value(forHTTPHeaderField: "Range")
        var key = url.path
        if let q = url.query { key += "?" + q }
        let (status, headers, body): (Int, [String: String], Data) = MirrorServer.with { c in
            c.requests.append(key)
            guard let real = c.files[key] else { return (404, [:], Data()) }
            let b = c.corrupt[key] ?? real
            if let range, range.hasPrefix("bytes="), let start = Int(range.dropFirst(6).dropLast()) {
                guard start < b.count else { return (416, [:], Data()) }
                return (206, ["Content-Range": "bytes \(start)-\(b.count - 1)/\(b.count)"], b.subdata(in: start..<b.count))
            }
            return (200, [:], b)
        }
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                   headerFields: headers.merging(["Content-Length": String(body.count)]) { a, _ in a })!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class OfficialContentTests: XCTestCase {
    var dir: URL!
    let game = "Beyond All Reason test-1-abc"
    let pkg = "0123456789abcdef0123456789abcdef"
    let files: [String: Data] = [
        "modinfo.lua": Data("return { name = 'Beyond All Reason', version = 'test-1-abc' }".utf8),
        "units/a.lua": Data(repeating: 65, count: 5000),
        "units/b.lua": Data(repeating: 66, count: 7000),
        "units/c.lua": Data(repeating: 67, count: 9000),
        "units/c copy.lua": Data(repeating: 67, count: 9000),
    ]
    let map = Data((0..<50_000).map { UInt8(truncatingIfNeeded: $0 &* 13) })

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("official-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var served: [String: Data] = [:]
        var sdp = Data()
        for (name, d) in files.sorted(by: { $0.key < $1.key }) {
            sdp.append(sdpRecord(name, d))
            served["/byar/" + Rapid.poolPath(md5(d))] = gzipped(d)
        }
        served["/byar/packages/\(pkg).sdp"] = gzipped(sdp)
        served["/byar/versions.gz"] = gzipped(Data("byar:test,\(pkg),,\(game)\nbyar:old,ffffffffffffffffffffffffffffffff,,Old\n".utf8))
        let entry: [String: Any] = ["filename": "tiny_map_1.0.sd7", "springname": "Tiny Map 1.0", "md5": md5(map),
                                    "category": "map", "size": map.count,
                                    "mirrors": ["https://bar.test/file/tiny_map_1.0.sd7"]]
        served["/find?category=map&springname=Tiny%20Map%201.0"] = try JSONSerialization.data(withJSONObject: [entry])
        served["/find?category=map&springname=Nowhere"] = Data("[]".utf8)
        served["/file/tiny_map_1.0.sd7"] = map
        MirrorServer.with { $0 = .init(files: served) }
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    var data: URL { dir.appendingPathComponent("write", isDirectory: true) }
    var ownContent: URL { dir.appendingPathComponent("content", isDirectory: true) }

    func make(free: Int64? = nil) -> OfficialContent {
        var c = OfficialConfiguration(dataDirectory: data, otherDataDirectories: [ownContent])
        c.rapidRepo = URL(string: "https://bar.test/byar")!
        c.mapSearch = URL(string: "https://bar.test/find")!
        c.concurrency = 2
        c.retries = 1
        c.reserveBytes = 1000
        c.freeSpace = { _ in free }
        let s = URLSessionConfiguration.ephemeral
        s.protocolClasses = [MirrorServer.self]
        c.session = s
        return OfficialContent(configuration: c)
    }

    func put(_ root: URL, _ path: String, _ d: Data) throws {
        let u = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try d.write(to: u)
    }

    func testPlanThenFetchSharingPools() async throws {
        let a = files["units/a.lua"]!, b = files["units/b.lua"]!
        try put(data, Rapid.poolPath(md5(a)), gzipped(a))
        try put(ownContent, Rapid.poolPath(md5(b)), gzipped(b))
        let c = make()
        let plan = try await c.plan(game: game)
        XCTAssertEqual(plan.entries, 5)
        XCTAssertEqual(plan.pool.present, [md5(a)])
        XCTAssertEqual(Array(plan.pool.link.keys), [md5(b)])
        XCTAssertEqual(Set(plan.pool.fetch), [md5(files["modinfo.lua"]!), md5(files["units/c.lua"]!)])
        XCTAssertFalse(c.has(game: game))
        XCTAssertFalse(c.has(map: "Tiny Map 1.0"))

        let progress = OfficialLog()
        let r = try await c.ensure(game: game, map: "Tiny Map 1.0") { progress.add($0) }
        XCTAssertEqual(r.gameHash, pkg)
        XCTAssertEqual(r.poolPresent, 1)
        XCTAssertEqual(r.poolLinked, 1)
        XCTAssertEqual(r.poolFetched, 2)
        XCTAssertEqual(r.mapFile, "tiny_map_1.0.sd7")
        XCTAssertEqual(progress.last?.phase, .done)
        XCTAssertEqual(progress.last?.fraction, 1)
        XCTAssertTrue(progress.phases.contains(.map) && progress.phases.contains(.game))
        XCTAssertTrue(c.has(game: game))
        XCTAssertTrue(c.has(map: "Tiny Map 1.0"))
        XCTAssertEqual(try Data(contentsOf: data.appendingPathComponent("maps/tiny_map_1.0.sd7")), map)
        for d in files.values {
            let (m, _) = try Gzip.contentsMD5(of: data.appendingPathComponent(Rapid.poolPath(md5(d))))
            XCTAssertEqual(m, md5(d))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: data.appendingPathComponent("packages/\(pkg).sdp").path))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: data.appendingPathComponent("rapid/bar.test/byar/versions.gz").path))

        // A fresh instance reads the index; nothing more is fetched.
        MirrorServer.with { $0.requests = [] }
        let again = try await make().ensure(game: game, map: "Tiny Map 1.0")
        XCTAssertNil(again.gameHash)
        XCTAssertNil(again.mapFile)
        XCTAssertTrue(MirrorServer.with { $0.requests.isEmpty })
    }

    func testOwnContentPackageCountsAsPresent() throws {
        try put(ownContent, "rapid/repos-cdn.beyondallreason.dev/byar/versions.gz",
                gzipped(Data("byar:test,\(pkg),,\(game)\n".utf8)))
        XCTAssertFalse(make().has(game: game))
        try put(ownContent, "packages/\(pkg).sdp", Data([1]))
        XCTAssertTrue(make().has(game: game))
        XCTAssertFalse(make().has(game: "Beyond All Reason test-2-def"))
    }

    func testBadPoolFileFailsAndPackageStaysOut() async throws {
        let cPath = "/byar/" + Rapid.poolPath(md5(files["units/c.lua"]!))
        MirrorServer.with { $0.corrupt[cPath] = gzipped(Data("wrong".utf8)) }
        do {
            try await make().ensure(game: game, map: nil)
            XCTFail("expected a failure")
        } catch OfficialError.filesFailed(let f) {
            XCTAssertEqual(f.count, 1)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.appendingPathComponent("packages/\(pkg).sdp").path))
        XCTAssertFalse(make().has(game: game))
        // The next try fetches only what is missing.
        MirrorServer.with { $0.corrupt = [:]; $0.requests = [] }
        let r = try await make().ensure(game: game, map: nil)
        XCTAssertEqual(r.poolFetched, 1)
        XCTAssertEqual(r.poolPresent, 3)
        XCTAssertTrue(make().has(game: game))
    }

    func testResumesAPartialMap() async throws {
        try put(data, ".bar-official/partial/map-\(md5(map))", map.prefix(20_000))
        try await make().ensure(game: nil, map: "Tiny Map 1.0")
        XCTAssertEqual(try Data(contentsOf: data.appendingPathComponent("maps/tiny_map_1.0.sd7")), map)
    }

    func testErrors() async throws {
        await XCTAssertThrowsAsync(try await self.make().ensure(game: "Beyond All Reason test-9-zzz", map: nil)) {
            XCTAssertEqual($0 as? OfficialError, .gameNotFound("Beyond All Reason test-9-zzz"))
        }
        await XCTAssertThrowsAsync(try await self.make().ensure(game: nil, map: "Nowhere")) {
            XCTAssertEqual($0 as? OfficialError, .mapNotFound("Nowhere"))
        }
        await XCTAssertThrowsAsync(try await self.make(free: 10_000).ensure(game: self.game, map: "Tiny Map 1.0")) {
            guard case .noSpace(let need, let free)? = $0 as? OfficialError else { return XCTFail("\($0)") }
            XCTAssertEqual(free, 10_000)
            XCTAssertGreaterThan(need, 50_000)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.appendingPathComponent("maps").path))
        MirrorServer.with { $0.corrupt["/file/tiny_map_1.0.sd7"] = Data(repeating: 0, count: 50_000) }
        await XCTAssertThrowsAsync(try await self.make().ensure(game: nil, map: "Tiny Map 1.0")) {
            guard case .mapMismatch? = $0 as? OfficialError else { return XCTFail("\($0)") }
        }
    }

    func testCancelLeavesNoPackage() async throws {
        let c = make()
        let t = Task { try await c.ensure(game: game, map: "Tiny Map 1.0") }
        t.cancel()
        _ = try? await t.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: data.appendingPathComponent("packages/\(pkg).sdp").path))
    }
}

final class OfficialLog: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [OfficialProgress] = []
    func add(_ p: OfficialProgress) { lock.lock(); all.append(p); lock.unlock() }
    var last: OfficialProgress? { lock.lock(); defer { lock.unlock() }; return all.last }
    var phases: Set<OfficialProgress.Phase> { lock.lock(); defer { lock.unlock() }; return Set(all.map(\.phase)) }
}

func XCTAssertThrowsAsync<T>(_ body: @autoclosure () async throws -> T, file: StaticString = #filePath, line: UInt = #line,
                             _ check: (Error) -> Void = { _ in }) async {
    do {
        _ = try await body()
        XCTFail("expected an error", file: file, line: line)
    } catch {
        check(error)
    }
}
