import CryptoKit
import Foundation

public enum SHA256File {
    /// Lowercase hex sha256 of a file, read in 1 MB chunks.
    public static func hex(of url: URL) throws -> String {
        var hasher = SHA256()
        try update(&hasher, from: url, upTo: nil)
        return hex(hasher.finalize())
    }

    /// Feeds the first `limit` bytes of a file (all of it when nil) into a hasher.
    static func update(_ hasher: inout SHA256, from url: URL, upTo limit: Int64?) throws {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var left = limit ?? Int64.max
        while left > 0 {
            let chunk = try h.read(upToCount: Int(min(left, 1 << 20))) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            left -= Int64(chunk.count)
        }
    }

    static func hex<D: Digest>(_ d: D) -> String {
        let digits = Array("0123456789abcdef".utf8)
        var out = [UInt8]()
        out.reserveCapacity(64)
        for b in d {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 0xf)])
        }
        return String(decoding: out, as: UTF8.self)
    }
}

enum LocalFS {
    static func stat(_ url: URL) -> LocalFile? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              (a[.type] as? FileAttributeType) == .typeRegular,
              let size = (a[.size] as? NSNumber)?.int64Value,
              let date = a[.modificationDate] as? Date else { return nil }
        return LocalFile(size: size, mtime: date.timeIntervalSince1970)
    }

    /// Every regular file under `root/<top>` for each top level name, keyed by path
    /// relative to `root`. Nothing outside those directories is looked at.
    static func scan(root: URL, topLevels: Set<String>) -> [String: LocalFile] {
        var out: [String: LocalFile] = [:]
        for top in topLevels.sorted() {
            let dir = root.appendingPathComponent(top, isDirectory: true)
            guard let e = FileManager.default.enumerator(atPath: dir.path) else { continue }
            while let sub = e.nextObject() as? String {
                guard let a = e.fileAttributes,
                      (a[.type] as? FileAttributeType) == .typeRegular,
                      let size = (a[.size] as? NSNumber)?.int64Value,
                      let date = a[.modificationDate] as? Date else { continue }
                out[top + "/" + sub] = LocalFile(size: size, mtime: date.timeIntervalSince1970)
            }
        }
        return out
    }

    static func size(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    /// POSIX rename: atomic, replaces an existing file at `to`.
    static func moveIntoPlace(_ from: URL, _ to: URL) throws {
        try FileManager.default.createDirectory(at: to.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        if rename(from.path, to.path) != 0 {
            throw CocoaError(.fileWriteUnknown, userInfo: [
                NSFilePathErrorKey: to.path,
                NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO),
            ])
        }
    }
}
