import Compression
import CAstc
import Foundation

/// A zip archive read through a memory map, so a 100 MB map archive or the texture
/// overlay costs no memory up front. Stored and deflated entries, no zip64.
struct ZipFile {
    struct Entry {
        let path: String
        let method: UInt16
        let crc: UInt32
        let compressedSize: Int
        let size: Int
        let localHeader: Int
        var isDirectory: Bool { path.hasSuffix("/") }
    }

    let entries: [Entry]
    let data: Data

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        entries = try data.withUnsafeBytes { raw -> [Entry] in
            let b = raw.bindMemory(to: UInt8.self)
            func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
            func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
            var eocd = -1
            var i = b.count - 22
            while i >= max(0, b.count - 22 - 65535) {
                if b[i] == 0x50, b[i + 1] == 0x4b, b[i + 2] == 5, b[i + 3] == 6 { eocd = i; break }
                i -= 1
            }
            guard eocd >= 0 else { throw ZipError.notZip }
            let count = u16(eocd + 10)
            var p = u32(eocd + 16)
            var out: [Entry] = []
            out.reserveCapacity(count)
            for _ in 0..<count {
                guard p + 46 <= b.count, u32(p) == 0x02014b50 else { throw ZipError.corrupt("central directory") }
                let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
                guard p + 46 + nameLen <= b.count else { throw ZipError.corrupt("name") }
                let name = String(decoding: UnsafeBufferPointer(rebasing: b[(p + 46)..<(p + 46 + nameLen)]), as: UTF8.self)
                if u16(p + 8) & 1 != 0 { throw ZipError.unsupported("\(name) is encrypted") }
                out.append(Entry(path: name, method: UInt16(u16(p + 10)), crc: UInt32(u32(p + 16)),
                                 compressedSize: u32(p + 20), size: u32(p + 24), localHeader: u32(p + 42)))
                p += 46 + nameLen + extraLen + commentLen
            }
            return out
        }
    }

    /// Where the entry's stored bytes start.
    func dataRange(_ e: Entry) throws -> Range<Int> {
        try data.withUnsafeBytes { raw in
            let b = raw.bindMemory(to: UInt8.self)
            func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
            let h = e.localHeader
            guard h + 30 <= b.count, u16(h) == 0x4b50, u16(h + 2) == 0x0403 else { throw ZipError.corrupt("local header of \(e.path)") }
            let start = h + 30 + u16(h + 26) + u16(h + 28)
            guard start + e.compressedSize <= b.count else { throw ZipError.corrupt("\(e.path) runs past the end") }
            return start..<(start + e.compressedSize)
        }
    }

    /// The entry's bytes, inflated.
    func read(_ e: Entry) throws -> Data {
        let r = try dataRange(e)
        switch e.method {
        case 0:
            return data.subdata(in: r)
        case 8:
            if e.size == 0 { return Data() }
            var out = Data(count: e.size)
            let n = out.withUnsafeMutableBytes { dst in
                data.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                              src.bindMemory(to: UInt8.self).baseAddress! + r.lowerBound, r.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard n == e.size else { throw ZipError.corrupt("\(e.path) inflates to \(n) of \(e.size) bytes") }
            return out
        default:
            throw ZipError.unsupported("\(e.path) uses method \(e.method)")
        }
    }
}

/// Writes a zip archive entry by entry to a file: deflated, fixed timestamps, no zip64,
/// as content/astc's Python zipfile writes the overlays (same names and contents; the
/// deflate bytes differ).
final class ZipWriter {
    private struct Central { let name: [UInt8]; let method: UInt16; let crc: UInt32; let csize: Int; let size: Int; let offset: Int }
    private let handle: FileHandle
    private var offset = 0
    private var central: [Central] = []
    /// 2026-01-01 00:00:00, content/astc's STAMP, as a DOS date and time.
    private let dosDate: UInt16 = (46 << 9) | (1 << 5) | 1
    private let dosTime: UInt16 = 0

    init(url: URL) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
    }

    /// Adds an entry, deflating it.
    func add(_ name: String, _ bytes: Data) throws {
        let crc = bytes.withUnsafeBytes { bar_crc32(0, $0.baseAddress, $0.count) }
        var packed = Data()
        var method: UInt16 = 0
        if !bytes.isEmpty {
            let cap = bytes.count + bytes.count / 8 + 1024
            var out = Data(count: cap)
            let n = out.withUnsafeMutableBytes { dst in
                bytes.withUnsafeBytes { src in
                    compression_encode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, cap,
                                              src.bindMemory(to: UInt8.self).baseAddress!, bytes.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            if n > 0 && n < bytes.count { out.count = n; packed = out; method = 8 }
        }
        if method == 0 { packed = bytes }
        try addRaw(name, method: method, crc: crc, size: bytes.count, stored: packed)
    }

    /// Adds an entry whose stored bytes (already deflated or stored) come from another
    /// archive, with no recompression.
    func addRaw(_ name: String, method: UInt16, crc: UInt32, size: Int, stored: Data) throws {
        let n = Array(name.utf8)
        var h = Data()
        h.le32(0x04034b50); h.le16(20); h.le16(0x0800); h.le16(method)
        h.le16(dosTime); h.le16(dosDate); h.le32(crc)
        h.le32(UInt32(stored.count)); h.le32(UInt32(size))
        h.le16(UInt16(n.count)); h.le16(0)
        h.append(contentsOf: n)
        try handle.write(contentsOf: h)
        try handle.write(contentsOf: stored)
        central.append(Central(name: n, method: method, crc: crc, csize: stored.count, size: size, offset: offset))
        offset += h.count + stored.count
        guard offset < 0xFFFF_FFFF else { throw ZipError.unsupported("archive over 4 GB") }
    }

    func finish() throws {
        var d = Data()
        for c in central {
            d.le32(0x02014b50); d.le16(0x0314); d.le16(20); d.le16(0x0800); d.le16(c.method)
            d.le16(dosTime); d.le16(dosDate); d.le32(c.crc)
            d.le32(UInt32(c.csize)); d.le32(UInt32(c.size))
            d.le16(UInt16(c.name.count)); d.le16(0); d.le16(0); d.le16(0); d.le16(0)
            d.le32(0o644 << 16); d.le32(UInt32(c.offset))
            d.append(contentsOf: c.name)
        }
        var e = Data()
        e.le32(0x06054b50); e.le16(0); e.le16(0)
        e.le16(UInt16(central.count)); e.le16(UInt16(central.count))
        e.le32(UInt32(d.count)); e.le32(UInt32(offset)); e.le16(0)
        try handle.write(contentsOf: d)
        try handle.write(contentsOf: e)
        try handle.synchronize()
        try handle.close()
    }
}

extension Data {
    mutating func le16(_ v: UInt16) { append(UInt8(v & 0xff)); append(UInt8(v >> 8)) }
    mutating func le32(_ v: UInt32) { for i in 0..<4 { append(UInt8((v >> (8 * UInt32(i))) & 0xff)) } }
}
