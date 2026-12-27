import Compression
import CryptoKit
import Foundation

public enum GzipError: Error, CustomStringConvertible, Equatable {
    case notGzip
    case corrupt
    case truncated

    public var description: String {
        switch self {
        case .notGzip: return "not a gzip stream"
        case .corrupt: return "corrupt gzip stream"
        case .truncated: return "gzip stream ends early"
        }
    }
}

/// Gzip reading for rapid files (versions.gz, .sdp packages, pool files), on Apple's
/// Compression framework, which inflates raw DEFLATE (RFC 1951) once the gzip header
/// (RFC 1952) is skipped. Only the first member is read; rapid writes one.
public enum Gzip {
    /// Bytes before the DEFLATE data, or nil when `d` does not start with a gzip header.
    static func headerLength(_ d: Data) -> Int? {
        let b = [UInt8](d.prefix(1 << 16))
        guard b.count >= 10, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { return nil }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 {
            guard i + 2 <= b.count else { return nil }
            i += 2 + (Int(b[i]) | Int(b[i + 1]) << 8)
        }
        for bit: UInt8 in [8, 16] where flags & bit != 0 {
            while i < b.count, b[i] != 0 { i += 1 }
            i += 1
        }
        if flags & 2 != 0 { i += 2 }
        return i <= b.count ? i : nil
    }

    /// Inflates the chunks `next` returns (nil at the end) and hands each decoded piece
    /// to `sink`. The first chunk must hold the whole gzip header.
    static func inflate(next: () throws -> Data?, sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        guard let head = try next(), let h = headerLength(head) else { throw GzipError.notGzip }
        let s = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { s.deallocate() }
        guard compression_stream_init(s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw GzipError.corrupt
        }
        defer { compression_stream_destroy(s) }
        let outSize = 1 << 16
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: outSize)
        defer { out.deallocate() }
        var empty: UInt8 = 0
        var input: Data? = head.subdata(in: head.startIndex + h..<head.endIndex)
        var done = false
        while !done {
            let last = input == nil
            let chunk = input ?? Data()
            try chunk.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                try withUnsafePointer(to: &empty) { e in
                    s.pointee.src_ptr = src.bindMemory(to: UInt8.self).baseAddress ?? e
                    s.pointee.src_size = src.count
                    repeat {
                        s.pointee.dst_ptr = out
                        s.pointee.dst_size = outSize
                        let st = compression_stream_process(s, last ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                        let n = outSize - s.pointee.dst_size
                        if n > 0 { try sink(UnsafeRawBufferPointer(start: out, count: n)) }
                        switch st {
                        case COMPRESSION_STATUS_END: done = true
                        case COMPRESSION_STATUS_OK: break
                        default: throw GzipError.corrupt
                        }
                    } while !done && (s.pointee.src_size > 0 || s.pointee.dst_size == 0)
                }
            }
            if done { break }
            if last { throw GzipError.truncated }
            input = try next()
        }
    }

    /// The whole decompressed contents of a gzip file held in memory.
    public static func decompress(_ data: Data) throws -> Data {
        var out = Data()
        var given = false
        try inflate(next: {
            defer { given = true }
            return given ? nil : data
        }, sink: { out.append(contentsOf: $0) })
        return out
    }

    /// MD5 (lowercase hex) and size of a gzip file's decompressed contents, read in
    /// 1 MB pieces. A rapid pool file is named by this MD5.
    public static func contentsMD5(of url: URL) throws -> (md5: String, size: Int64) {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var md5 = Insecure.MD5()
        var size: Int64 = 0
        try inflate(next: {
            let d = try h.read(upToCount: 1 << 20) ?? Data()
            return d.isEmpty ? nil : d
        }, sink: { b in
            md5.update(bufferPointer: b)
            size += Int64(b.count)
        })
        return (SHA256File.hex(md5.finalize()), size)
    }
}

public enum MD5File {
    /// Lowercase hex MD5 of a file's bytes, read in 1 MB pieces.
    public static func hex(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var md5 = Insecure.MD5()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { md5.update(data: d) }
        return SHA256File.hex(md5.finalize())
    }
}
