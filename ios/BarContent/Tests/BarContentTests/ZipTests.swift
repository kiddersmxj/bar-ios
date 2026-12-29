import XCTest
@testable import BarContent

final class ZipTests: XCTestCase {
    /// An archive as build-archive writes one (deflated, lowercase paths), plus a stored
    /// entry and an empty one, made by the Mac's own zip.
    func testReadsStoredAndDeflated() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ziptest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("luaui/widgets"), withIntermediateDirectories: true)
        let widget = String(repeating: "function widget:GetInfo() return {} end\n", count: 200)
        try widget.write(to: dir.appendingPathComponent("luaui/widgets/touch_input.lua"), atomically: true, encoding: .utf8)
        try Data().write(to: dir.appendingPathComponent("empty.txt"))
        try "return { name = 'x' }".write(to: dir.appendingPathComponent("modinfo.lua"), atomically: true, encoding: .utf8)
        func zip(_ args: [String]) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            p.currentDirectoryURL = dir
            p.arguments = ["-q"] + args
            try p.run()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
        }
        try zip(["-9", "t.sdz", "luaui/widgets/touch_input.lua", "empty.txt"])
        try zip(["-0", "t.sdz", "modinfo.lua"])

        let z = try ZipArchive(contentsOf: dir.appendingPathComponent("t.sdz"))
        XCTAssertEqual(Set(z.entries.map(\.path)), ["luaui/widgets/touch_input.lua", "empty.txt", "modinfo.lua"])
        let w = try XCTUnwrap(z.entries.first { $0.path.hasSuffix("touch_input.lua") })
        XCTAssertEqual(w.method, 8)
        XCTAssertLessThan(w.compressedSize, w.size)
        XCTAssertEqual(String(decoding: try z.read(w), as: UTF8.self), widget)
        let m = try XCTUnwrap(z.entries.first { $0.path == "modinfo.lua" })
        XCTAssertEqual(m.method, 0)
        XCTAssertEqual(String(decoding: try z.read(m), as: UTF8.self), "return { name = 'x' }")
        XCTAssertEqual(try z.read(try XCTUnwrap(z.entries.first { $0.path == "empty.txt" })), Data())
    }

    func testNotZip() {
        XCTAssertThrowsError(try ZipArchive(data: Data("not a zip at all, just some text bytes".utf8))) {
            XCTAssertEqual($0 as? ZipError, .notZip)
        }
    }
}
