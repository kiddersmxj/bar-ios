import Foundation

/// What the syncer remembers between runs, kept in the state directory.
public struct SyncState: Codable, Sendable, Equatable {
    /// A file this syncer wrote or hashed, with the size and mtime it had then. If both
    /// still match, the file is trusted without hashing it again.
    public struct Record: Codable, Sendable, Equatable {
        public var size: Int64
        public var sha256: String
        public var mtime: Double

        public init(size: Int64, sha256: String, mtime: Double) {
            self.size = size
            self.sha256 = sha256
            self.mtime = mtime
        }
    }

    public var version: Int = 1
    /// The manifest id of the last sync that finished. Cleared when a sync of a different
    /// id starts, so a half finished sync is never mistaken for a complete one.
    public var completedID: String?
    public var files: [String: Record] = [:]

    public init(completedID: String? = nil, files: [String: Record] = [:]) {
        self.completedID = completedID
        self.files = files
    }

    /// Missing or unreadable state is an empty state: the next sync hashes what it finds.
    public static func load(from url: URL) -> SyncState {
        guard let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(SyncState.self, from: data),
              s.version == 1 else { return SyncState() }
        return s
    }

    public func save(to url: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
    }
}

/// A file on disk under the content directory.
public struct LocalFile: Sendable, Equatable {
    public var size: Int64
    public var mtime: Double

    public init(size: Int64, mtime: Double) {
        self.size = size
        self.mtime = mtime
    }
}

public struct SyncPlan: Sendable, Equatable {
    /// Missing, wrong size, or known to hold other content.
    public var download: [Manifest.File] = []
    /// Right size but not recorded as checked: hash before trusting.
    public var verify: [Manifest.File] = []
    /// Recorded with this sha256 and unchanged since.
    public var keep: [Manifest.File] = []
    /// On disk under a scanned directory but not in the manifest.
    public var delete: [String] = []

    public var downloadBytes: Int64 { download.reduce(0) { $0 + $1.size } }
}

public enum Planner {
    public static func plan(manifest: Manifest, state: SyncState, local: [String: LocalFile]) -> SyncPlan {
        var plan = SyncPlan()
        var wanted = Set<String>()
        for f in manifest.files {
            wanted.insert(f.path)
            guard let l = local[f.path], l.size == f.size else {
                plan.download.append(f)
                continue
            }
            if let r = state.files[f.path], r.size == l.size, r.mtime == l.mtime {
                if r.sha256 == f.sha256 {
                    plan.keep.append(f)
                } else {
                    plan.download.append(f)
                }
            } else {
                plan.verify.append(f)
            }
        }
        plan.delete = local.keys.filter { !wanted.contains($0) }.sorted()
        return plan
    }

    /// The quick check: the last finished sync was this manifest and every file is
    /// there at its size. `stat` is called once per file; no directory walk, no hashing.
    public static func isComplete(manifest: Manifest, state: SyncState,
                                  stat: (String) -> LocalFile?) -> Bool {
        guard state.completedID == manifest.id else { return false }
        for f in manifest.files {
            guard let l = stat(f.path), l.size == f.size else { return false }
        }
        return true
    }
}
