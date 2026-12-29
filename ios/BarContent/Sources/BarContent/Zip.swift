import Compression
import Foundation

public enum ZipError: Error, CustomStringConvertible, Equatable {
    case notZip
    case corrupt(String)
    case unsupported(String)

    public var description: String {
        switch self {
        case .notZip: return "not a zip archive"
        case .corrupt(let what): return "corrupt zip archive: \(what)"
        case .unsupported(let what): return "unsupported zip entry: \(what)"
        }
    }
}

/// Reads a small zip archive held in memory: stored and deflated entries, no zip64, no
/// encryption. Enough for the .sdz overlays game/build-archive writes (bar-touch.sdz,
/// about 0.3 MB), from which the app copies the touch widgets into the write dir.
public struct ZipArchive {
    public struct Entry {
        public let path: String
        public let method: UInt16
        public let compressedSize: Int
        public let size: Int
        let localHeader: Int
    }

    public let entries: [Entry]
    private let data: Data

    public init(data: Data) throws {
        self.data = data
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        // The end of central directory record: the last PK\5\6 within the comment's reach.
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
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(p) == 0x02014b50 else { throw ZipError.corrupt("central directory") }
            let flags = u16(p + 8), method = UInt16(u16(p + 10))
            let csize = u32(p + 20), size = u32(p + 24)
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            let local = u32(p + 42)
            guard p + 46 + nameLen <= b.count else { throw ZipError.corrupt("name") }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            if flags & 1 != 0 { throw ZipError.unsupported("\(name) is encrypted") }
            out.append(Entry(path: name, method: method, compressedSize: csize, size: size, localHeader: local))
            p += 46 + nameLen + extraLen + commentLen
        }
        entries = out
    }

    public init(contentsOf url: URL) throws {
        try self.init(data: try Data(contentsOf: url))
    }

    /// The entry's bytes, inflated.
    public func read(_ e: Entry) throws -> Data {
        let b = data
        let base = b.startIndex
        func u16(_ i: Int) -> Int { Int(b[base + i]) | Int(b[base + i + 1]) << 8 }
        let h = e.localHeader
        guard h + 30 <= b.count, u16(h) == 0x4b50, u16(h + 2) == 0x0403 else { throw ZipError.corrupt("local header of \(e.path)") }
        let start = h + 30 + u16(h + 26) + u16(h + 28)
        guard start + e.compressedSize <= b.count else { throw ZipError.corrupt("\(e.path) runs past the end") }
        let raw = b.subdata(in: (base + start)..<(base + start + e.compressedSize))
        switch e.method {
        case 0:
            return raw
        case 8:
            if e.size == 0 { return Data() }
            // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), as zip stores it.
            var out = Data(count: e.size)
            let n = out.withUnsafeMutableBytes { dst in
                raw.withUnsafeBytes { src in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, raw.count,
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
