import Foundation

/// The content server's manifest (`GET /manifest.json`). Format 1 is described in
/// docs/content.md.
public struct Manifest: Codable, Sendable, Equatable {
    public struct File: Codable, Sendable, Equatable, Hashable {
        public var path: String
        public var size: Int64
        public var sha256: String

        public init(path: String, size: Int64, sha256: String) {
            self.path = path
            self.size = size
            self.sha256 = sha256
        }
    }

    public var format: Int
    public var id: String
    public var generated: String?
    public var engine: String?
    public var game: String?
    public var map: String?
    public var maps: [String]?
    public var totalSize: Int64?
    public var files: [File]

    enum CodingKeys: String, CodingKey {
        case format, id, generated, engine, game, map, maps, files
        case totalSize = "total_size"
    }

    public init(format: Int = 1, id: String, files: [File]) {
        self.format = format
        self.id = id
        self.files = files
    }

    public static let supportedFormat = 1

    /// Decodes and validates a manifest. Throws if any path could escape the content
    /// directory, so the rest of the code can join paths without checking again.
    public static func decode(_ data: Data) throws -> Manifest {
        let m = try JSONDecoder().decode(Manifest.self, from: data)
        try m.validate()
        return m
    }

    public func validate() throws {
        guard format == Manifest.supportedFormat else {
            throw ManifestError.unsupportedFormat(format)
        }
        var seen = Set<String>()
        for f in files {
            guard Manifest.isSafe(path: f.path) else { throw ManifestError.badPath(f.path) }
            guard seen.insert(f.path).inserted else { throw ManifestError.duplicatePath(f.path) }
            guard f.size >= 0 else { throw ManifestError.badSize(f.path) }
            guard Manifest.isSHA256(f.sha256) else { throw ManifestError.badHash(f.path) }
        }
    }

    /// Relative, slash separated, no empty, `.` or `..` parts, and no top level name
    /// starting with a dot (those are reserved for the syncer's own state).
    public static func isSafe(path: String) -> Bool {
        if path.isEmpty || path.hasPrefix("/") || path.contains("\\") || path.contains("\0") {
            return false
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        for p in parts where p.isEmpty || p == "." || p == ".." {
            return false
        }
        return !(parts.first?.hasPrefix(".") ?? true)
    }

    static func isSHA256(_ s: String) -> Bool {
        s.utf8.count == 64 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// A Touch overlay (`games/<name>-touch.sdz`, archive name `... Touch`). The app ships
    /// its own, so a content server's are never downloaded or mounted (docs/content.md).
    public static func isTouchOverlay(path: String) -> Bool {
        let parts = path.split(separator: "/")
        return parts.count == 2 && parts[0] == "games" && parts[1].lowercased().hasSuffix("-touch.sdz")
    }

    /// The manifest without its Touch overlays.
    public func withoutTouchOverlays() -> Manifest {
        var m = self
        m.files = files.filter { !Manifest.isTouchOverlay(path: $0.path) }
        return m
    }

    /// First path component of every file: the only directories the syncer scans or
    /// deletes in.
    public var topLevels: Set<String> {
        Set(files.compactMap { $0.path.split(separator: "/").first.map(String.init) })
    }
}

public enum ManifestError: Error, CustomStringConvertible, Equatable {
    case unsupportedFormat(Int)
    case badPath(String)
    case duplicatePath(String)
    case badSize(String)
    case badHash(String)

    public var description: String {
        switch self {
        case .unsupportedFormat(let f): return "manifest format \(f) is not supported"
        case .badPath(let p): return "manifest path is not safe: \(p)"
        case .duplicatePath(let p): return "manifest lists a path twice: \(p)"
        case .badSize(let p): return "manifest size is negative: \(p)"
        case .badHash(let p): return "manifest sha256 is not 64 lowercase hex: \(p)"
        }
    }
}
