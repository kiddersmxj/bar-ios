import Foundation

/// BAR's rapid format, as pr-downloader reads it (docs/cross-play.md, Content from BAR's
/// mirrors). A repo's `versions.gz` lists packages, a package (`packages/<hash>.sdp`)
/// lists files, and each file lives once in the shared pool as
/// `pool/<md5[0..2]>/<md5[2..]>.gz`, gzip of the file, named by the MD5 of its contents.
public enum Rapid {
    /// One `versions.gz` line: `tag,hash,depends,name`, depends separated by `|`.
    public struct Version: Equatable, Sendable {
        public var tag: String
        public var hash: String
        public var depends: [String]
        public var name: String
    }

    /// One `.sdp` entry: the file's path in the archive, the MD5 of its contents, its
    /// CRC32 and its uncompressed size.
    public struct Entry: Equatable, Sendable {
        public var name: String
        public var md5: String
        public var crc32: UInt32
        public var size: UInt32
    }

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case badSdp(offset: Int)

        public var description: String {
            switch self {
            case .badSdp(let o): return "package file cut short at byte \(o)"
            }
        }
    }

    /// The lines of a decompressed `versions.gz`. Lines with fewer than four fields or a
    /// hash that is not 32 hex digits are skipped (pr-downloader gives up on the whole
    /// file at such a line; one bad line should not cost every game).
    public static func parseVersions(_ text: String) -> [Version] {
        var out: [Version] = []
        for var line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            if line.last == "\r" { line = line.dropLast() }
            let f = line.split(separator: ",", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4, isMD5(f[1]) else { continue }
            out.append(Version(tag: f[0], hash: f[1].lowercased(),
                               depends: f[2].split(separator: "|").map(String.init), name: f[3]))
        }
        return out
    }

    /// The package for a game name exactly as a room announces it. Several tags (`byar:test`
    /// and a `byar:git:` one) name the same package; the first is as good as any.
    public static func find(_ name: String, in versions: [Version]) -> Version? {
        versions.first { $0.name == name }
    }

    /// The entries of a decompressed `.sdp`: per file a length byte, the name, 16 bytes
    /// MD5, 4 bytes CRC32 and 4 bytes size, both big endian.
    public static func parseSdp(_ data: Data) throws -> [Entry] {
        let b = [UInt8](data)
        var out: [Entry] = []
        var i = 0
        func be32(_ at: Int) -> UInt32 {
            UInt32(b[at]) << 24 | UInt32(b[at + 1]) << 16 | UInt32(b[at + 2]) << 8 | UInt32(b[at + 3])
        }
        while i < b.count {
            let n = Int(b[i])
            guard i + 1 + n + 24 <= b.count else { throw ParseError.badSdp(offset: i) }
            let name = String(decoding: b[(i + 1)..<(i + 1 + n)], as: UTF8.self)
            var j = i + 1 + n
            let md5 = hex(b[j..<(j + 16)])
            j += 16
            out.append(Entry(name: name, md5: md5, crc32: be32(j), size: be32(j + 4)))
            i = j + 8
        }
        return out
    }

    /// `pool/ab/cdef....gz` for a file's MD5, relative to a data dir.
    public static func poolPath(_ md5: String) -> String {
        "pool/\(md5.prefix(2))/\(md5.dropFirst(2)).gz"
    }

    public static func packagePath(_ hash: String) -> String { "packages/\(hash).sdp" }

    static func isMD5(_ s: String) -> Bool {
        s.utf8.count == 32 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) || (65...70).contains($0) }
    }

    static func hex<C: Collection>(_ bytes: C) -> String where C.Element == UInt8 {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count * 2)
        for x in bytes {
            out.append(digits[Int(x >> 4)])
            out.append(digits[Int(x & 0xf)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// What a package still needs. Each distinct pool file appears once: one already in
    /// the target pool is kept, one in another data dir's pool is linked from there (the
    /// own server content's pool, which holds most of any recent BAR build), the rest are
    /// fetched.
    public struct PoolPlan: Equatable, Sendable {
        public var present: [String] = []
        public var link: [String: URL] = [:]
        public var fetch: [String] = []
        /// Uncompressed bytes of the files to fetch.
        public var fetchRawBytes: Int64 = 0

        /// Bytes the fetch will take on disk and over the network, estimated from the
        /// uncompressed sizes: BAR's pool files come to about 0.6 of them gzipped (1.92 GB
        /// for 3.2 GB, measured 2026-12-27), and Lua and text, most of what changes
        /// between builds, to about 0.36. 0.65 plus a little per file errs high.
        public var estimatedBytes: Int64 { fetchRawBytes * 65 / 100 + Int64(fetch.count) * 256 }
    }

    public static func plan(_ entries: [Entry], present: (String) -> Bool, elsewhere: (String) -> URL?) -> PoolPlan {
        var p = PoolPlan()
        var seen = Set<String>()
        for e in entries where seen.insert(e.md5).inserted {
            if present(e.md5) {
                p.present.append(e.md5)
            } else if let u = elsewhere(e.md5) {
                p.link[e.md5] = u
            } else {
                p.fetch.append(e.md5)
                p.fetchRawBytes += Int64(e.size)
            }
        }
        return p
    }
}
