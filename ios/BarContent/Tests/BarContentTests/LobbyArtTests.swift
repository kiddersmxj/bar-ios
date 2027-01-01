// SPDX-License-Identifier: GPL-2.0-or-later
@testable import BarContent
import CoreGraphics
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// A PNG of a size, a left to right gradient.
func testImage(_ w: Int, _ h: Int, jpeg: Bool = false) -> Data {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for x in 0..<w {
        ctx.setFillColor(red: CGFloat(x) / CGFloat(w), green: 0.3, blue: 0.6, alpha: 1)
        ctx.fill(CGRect(x: x, y: 0, width: 1, height: h))
    }
    let out = NSMutableData()
    let d = CGImageDestinationCreateWithData(out, (jpeg ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(d)
    return out as Data
}

func imageSize(_ d: Data) -> (Int, Int, String)? {
    guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { return nil }
    return (i.width, i.height, CGImageSourceGetType(s) as String? ?? "")
}

final class LobbyArtTests: XCTestCase {
    var dir: URL!
    let skin = testImage(40, 30)
    let heading = testImage(1920, 666)
    let loading = testImage(3840, 2160, jpeg: true)
    let icon = testImage(512, 512)

    func manifestText() -> String {
        """
        # lobby art manifest: test
        # app path\tsource URL\thash\tprocessing
        skin/panel.png\thttps://bar.test/art/pool/\(md5(skin).prefix(2))/\(md5(skin).dropFirst(2)).gz\tmd5:\(md5(skin))\tcopy
        logo/headinglarge.png\thttps://bar.test/art/pool/\(md5(heading).prefix(2))/\(md5(heading).dropFirst(2)).gz\tmd5:\(md5(heading))\twidth:960
        backgrounds/loadingscreen_1.jpg\thttps://bar.test/art/pool/\(md5(loading).prefix(2))/\(md5(loading).dropFirst(2)).gz\tmd5:\(md5(loading))\tportrait:0.42
        logo/bar-icon.png\thttps://bar.test/art/icon.png\tsha256:\(SHA256File.hex(SHA256.hash(data: icon)))\twidth:180

        """
    }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lobbyart-" + UUID().uuidString)
        var served: [String: Data] = ["/art/icon.png": icon]
        for d in [skin, heading, loading] {
            served["/art/pool/\(md5(d).prefix(2))/\(md5(d).dropFirst(2)).gz"] = gzipped(d)
        }
        MirrorServer.with { $0 = .init(files: served) }
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func store(_ m: LobbyArt.Manifest) -> LobbyArt.Store {
        let s = URLSessionConfiguration.ephemeral
        s.protocolClasses = [MirrorServer.self]
        let st = LobbyArt.Store(manifest: m, root: dir, session: s)
        st.retries = 0
        return st
    }

    func testParse() throws {
        let m = try LobbyArt.parse(manifestText())
        XCTAssertEqual(m.items.map(\.op), [.copy, .width(960), .portrait(0.42), .width(180)])
        XCTAssertTrue(m.items[0].gzipped)
        XCTAssertFalse(m.items[3].gzipped)
        XCTAssertEqual(m.id.count, 64)
        XCTAssertThrowsError(try LobbyArt.parse("a.png\thttps://x/y\tmd5:zz\tcopy\n"))
        XCTAssertThrowsError(try LobbyArt.parse("a.png\thttps://x/y\tmd5:\(md5(skin))\tblur:3\n"))
        XCTAssertThrowsError(try LobbyArt.parse("../a.png\thttps://x/y\tmd5:\(md5(skin))\tcopy\n")) {
            XCTAssertEqual($0 as? LobbyArt.ArtError, .badPath("../a.png"))
        }
    }

    func testProcess() throws {
        XCTAssertEqual(try LobbyArt.process(skin, op: .copy, path: "a.png"), skin)
        let w = try LobbyArt.process(heading, op: .width(960), path: "h.png")
        XCTAssertEqual(imageSize(w)?.0, 960)
        XCTAssertEqual(imageSize(w)?.1, 333)
        XCTAssertEqual(imageSize(w)?.2, UTType.png.identifier)
        // Narrower than the width: unchanged.
        XCTAssertEqual(try LobbyArt.process(icon, op: .width(960), path: "i.png"), icon)
        let p = try LobbyArt.process(loading, op: .portrait(0.42), path: "l.jpg")
        XCTAssertEqual(imageSize(p)?.0, Int(2160 * 0.56))
        XCTAssertEqual(imageSize(p)?.1, 2160)
        XCTAssertEqual(imageSize(p)?.2, UTType.jpeg.identifier)
        let j = try LobbyArt.process(testImage(1200, 800, jpeg: true), op: .jpegWidth(720), path: "g.jpg")
        XCTAssertEqual(imageSize(j)?.0, 720)
        XCTAssertEqual(imageSize(j)?.1, 480)
        XCTAssertThrowsError(try LobbyArt.process(Data("nope".utf8), op: .width(10), path: "x.png"))
    }

    func testFetchThenComplete() async throws {
        let m = try LobbyArt.parse(manifestText())
        let old = dir.appendingPathComponent("0000000000000000", isDirectory: true)
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let st = store(m)
        XCTAssertFalse(st.isComplete)
        let seen = ArtProgressLog<LobbyArt.Progress>()
        try await st.fetch { seen.add($0) }
        XCTAssertTrue(st.isComplete)
        XCTAssertEqual(seen.all.last?.done, 4)
        XCTAssertEqual(try Data(contentsOf: st.directory.appendingPathComponent("skin/panel.png")), skin)
        XCTAssertEqual(imageSize(try Data(contentsOf: st.directory.appendingPathComponent("logo/bar-icon.png")))?.0, 180)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "an older manifest's art is removed")
        // Complete: nothing fetched again.
        MirrorServer.with { $0.requests = [] }
        try await store(m).fetch()
        XCTAssertEqual(MirrorServer.with { $0.requests }, [])
    }

    func testBadFileFailsAndRetryFetchesTheRest() async throws {
        let m = try LobbyArt.parse(manifestText())
        let key = "/art/pool/\(md5(skin).prefix(2))/\(md5(skin).dropFirst(2)).gz"
        MirrorServer.with { $0.corrupt[key] = gzipped(Data("wrong".utf8)) }
        do {
            try await store(m).fetch()
            XCTFail("a file with the wrong hash must fail")
        } catch let e as LobbyArt.ArtError {
            guard case .failed(1, let first, let why) = e else { return XCTFail("\(e)") }
            XCTAssertEqual(first, "skin/panel.png")
            XCTAssertEqual(why, "skin/panel.png does not match its hash")
        }
        XCTAssertFalse(store(m).isComplete)
        MirrorServer.with { $0.corrupt = [:]; $0.requests = [] }
        try await store(m).fetch()
        XCTAssertEqual(MirrorServer.with { $0.requests }, [key], "only the failed file again")
        XCTAssertTrue(store(m).isComplete)
    }

    func testSourceOverride() async throws {
        let m = try LobbyArt.parse(manifestText().replacingOccurrences(of: "https://bar.test/", with: "https://repos.example/"))
        let st = store(m)
        XCTAssertEqual(st.sourceURL(URL(string: "https://repos.example/art/icon.png")!).absoluteString,
                       "https://repos.example/art/icon.png")
        st.source = URL(string: "https://bar.test")
        XCTAssertEqual(st.sourceURL(URL(string: "https://repos.example/art/icon.png")!).absoluteString,
                       "https://bar.test/art/icon.png")
        try await st.fetch()
        XCTAssertTrue(st.isComplete)
    }
}

final class ArtProgressLog<T>: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var all: [T] = []
    func add(_ p: T) { lock.lock(); all.append(p); lock.unlock() }
}
