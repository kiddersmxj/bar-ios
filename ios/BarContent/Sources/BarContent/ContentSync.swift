import CryptoKit
import Foundation

public struct SyncConfiguration: @unchecked Sendable {
    /// `https://<host>/manifest.json`.
    public var manifestURL: URL
    /// Files are fetched from `dataURL/<path>`. Defaults to `data/` next to the manifest.
    public var dataURL: URL
    /// Where the files go. Only directories named by manifest paths are ever written,
    /// scanned or deleted in, so this must not be the engine's write dir.
    public var contentDirectory: URL
    /// State file, cached manifest and partial downloads. Defaults to
    /// `<contentDirectory>/.bar-sync`, which manifest paths cannot name.
    public var stateDirectory: URL
    /// Files downloaded at once.
    public var concurrency: Int = 12
    /// Further attempts per file after the first fails.
    public var retries: Int = 4
    public var session: URLSessionConfiguration

    public init(manifestURL: URL, contentDirectory: URL, stateDirectory: URL? = nil, dataURL: URL? = nil) {
        self.manifestURL = manifestURL
        self.dataURL = dataURL ?? manifestURL.deletingLastPathComponent().appendingPathComponent("data", isDirectory: true)
        self.contentDirectory = contentDirectory
        self.stateDirectory = stateDirectory ?? contentDirectory.appendingPathComponent(".bar-sync", isDirectory: true)
        let s = URLSessionConfiguration.default
        s.requestCachePolicy = .reloadIgnoringLocalCacheData
        s.urlCache = nil
        s.timeoutIntervalForRequest = 60
        s.waitsForConnectivity = false
        self.session = s
    }

    /// `Library/Application Support/bar/content` in the app sandbox (on macOS,
    /// `~/Library/Application Support/bar/content`).
    public static func defaultContentDirectory() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("bar", isDirectory: true)
            .appendingPathComponent("content", isDirectory: true)
    }
}

public enum SyncPhase: String, Sendable {
    case manifest, checking, verifying, downloading, deleting, done
}

public struct SyncProgress: Sendable, Equatable {
    public var phase: SyncPhase = .manifest
    public var bytesDone: Int64 = 0
    public var bytesTotal: Int64 = 0
    public var filesDone: Int = 0
    public var filesTotal: Int = 0
    public var filesFailed: Int = 0
}

public struct SyncReport: Sendable {
    public var manifestID: String
    /// True when the quick check passed and nothing was touched.
    public var upToDate: Bool
    public var manifestFromCache: Bool
    public var keptFiles = 0
    public var verifiedFiles = 0
    public var downloadedFiles = 0
    public var downloadedBytes: Int64 = 0
    public var deletedFiles = 0
    public var totalFiles = 0
    public var totalBytes: Int64 = 0
    public var seconds: Double = 0
}

public enum SyncError: Error, CustomStringConvertible {
    case manifestHTTP(Int)
    /// Some files failed after every retry. Everything else was kept, so the next sync
    /// fetches only these.
    case filesFailed([String: String])

    public var description: String {
        switch self {
        case .manifestHTTP(let s): return "manifest: HTTP \(s)"
        case .filesFailed(let f):
            let some = f.sorted { $0.key < $1.key }.prefix(5).map { "\($0.key): \($0.value)" }
            return "\(f.count) files failed: " + some.joined(separator: "; ")
        }
    }
}

/// Brings the content directory in line with the server's manifest. One sync at a time
/// per content directory. Cancel by cancelling the calling task; partial files stay and
/// the next sync resumes them with a Range request.
public final class ContentSync: Sendable {
    public let configuration: SyncConfiguration
    private let session: URLSession

    public init(configuration: SyncConfiguration) {
        self.configuration = configuration
        let s = configuration.session.copy() as! URLSessionConfiguration
        s.httpMaximumConnectionsPerHost = max(configuration.concurrency, 1)
        self.session = URLSession(configuration: s)
    }

    deinit { session.finishTasksAndInvalidate() }

    private var stateFile: URL { configuration.stateDirectory.appendingPathComponent("state.json") }
    private var manifestCache: URL { configuration.stateDirectory.appendingPathComponent("manifest.json") }
    private var partialDir: URL { configuration.stateDirectory.appendingPathComponent("partial", isDirectory: true) }

    public func sync(progress: (@Sendable (SyncProgress) -> Void)? = nil) async throws -> SyncReport {
        let started = Date()
        let cfg = configuration
        let fm = FileManager.default
        try fm.createDirectory(at: cfg.contentDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: partialDir, withIntermediateDirectories: true)
        excludeFromBackup(cfg.contentDirectory)
        excludeFromBackup(cfg.stateDirectory)

        let tracker = ProgressTracker(SyncProgress(), callback: progress)
        tracker.update(force: true) { $0.phase = .manifest }
        let (manifest, cached) = try await fetchManifest()
        let removedOverlays = ContentSync.removeTouchOverlays(in: cfg.contentDirectory)

        let book = StateBook(url: stateFile, state: SyncState.load(from: stateFile))
        var report = SyncReport(manifestID: manifest.id, upToDate: false, manifestFromCache: cached)
        report.deletedFiles = removedOverlays.count
        report.totalFiles = manifest.files.count
        report.totalBytes = manifest.files.reduce(0) { $0 + $1.size }

        tracker.update(force: true) { $0.phase = .checking }
        let root = cfg.contentDirectory
        if Planner.isComplete(manifest: manifest, state: book.snapshot(), stat: { LocalFS.stat(root.appendingPathComponent($0)) }) {
            report.upToDate = true
            report.keptFiles = manifest.files.count
            report.seconds = Date().timeIntervalSince(started)
            tracker.update(force: true) {
                $0.phase = .done
                $0.filesDone = manifest.files.count
                $0.filesTotal = manifest.files.count
                $0.bytesDone = report.totalBytes
                $0.bytesTotal = report.totalBytes
            }
            return report
        }

        // From here the directory is in flux: forget the last finished id first.
        book.update { $0.completedID = nil }
        try book.save()
        defer { try? book.save() }

        let state = book.snapshot()
        let previousTops = Set(state.files.keys.compactMap { $0.split(separator: "/").first.map(String.init) })
        let local = LocalFS.scan(root: root, topLevels: manifest.topLevels.union(previousTops))
        var plan = Planner.plan(manifest: manifest, state: state, local: local)
        report.keptFiles = plan.keep.count

        // Files of the right size with no record: hash them before trusting them.
        if !plan.verify.isEmpty {
            tracker.update(force: true) {
                $0.phase = .verifying
                $0.filesTotal = plan.verify.count
                $0.bytesTotal = plan.verify.reduce(0) { $0 + $1.size }
            }
            let bad = try await verifyAll(plan.verify, book: book, tracker: tracker)
            report.verifiedFiles = plan.verify.count - bad.count
            report.keptFiles += report.verifiedFiles
            plan.download += bad
        }

        // Largest first, so the maps are not left running alone at the end.
        let todo = plan.download.sorted { $0.size > $1.size }
        tracker.update(force: true) {
            $0 = SyncProgress(phase: .downloading, bytesDone: 0, bytesTotal: todo.reduce(0) { $0 + $1.size },
                              filesDone: 0, filesTotal: todo.count)
        }
        var failed: [String: String] = [:]
        if !todo.isEmpty {
            failed = try await downloadAll(todo, book: book, tracker: tracker)
            report.downloadedFiles = todo.count - failed.count
            report.downloadedBytes = todo.filter { failed[$0.path] == nil }.reduce(0) { $0 + $1.size }
        }
        try book.save()
        if !failed.isEmpty { throw SyncError.filesFailed(failed) }

        tracker.update(force: true) { $0.phase = .deleting }
        for path in plan.delete {
            try? fm.removeItem(at: root.appendingPathComponent(path))
            report.deletedFiles += 1
        }
        let wanted = Set(manifest.files.map(\.path))
        book.update { s in
            s.files = s.files.filter { wanted.contains($0.key) }
            s.completedID = manifest.id
        }
        try book.save()
        if let leftovers = try? fm.contentsOfDirectory(at: partialDir, includingPropertiesForKeys: nil) {
            for u in leftovers { try? fm.removeItem(at: u) }
        }

        report.seconds = Date().timeIntervalSince(started)
        tracker.update(force: true) { $0.phase = .done }
        return report
    }

    /// Brings only `paths` (manifest paths, such as `maps/x.sd7`) up to date, for one map
    /// the room wants before the next full sync. Paths the manifest does not list are
    /// returned as missing; nothing is deleted and the last full sync stays recorded.
    @discardableResult
    public func fetch(paths: Set<String>, progress: (@Sendable (SyncProgress) -> Void)? = nil) async throws -> (downloaded: Int, missing: [String]) {
        let cfg = configuration
        let fm = FileManager.default
        try fm.createDirectory(at: cfg.contentDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: partialDir, withIntermediateDirectories: true)
        let tracker = ProgressTracker(SyncProgress(), callback: progress)
        tracker.update(force: true) { $0.phase = .manifest }
        let (manifest, _) = try await fetchManifest()
        let wanted = manifest.files.filter { paths.contains($0.path) }
        let missing = paths.subtracting(wanted.map(\.path)).sorted()
        let book = StateBook(url: stateFile, state: SyncState.load(from: stateFile))
        let state = book.snapshot()
        let root = cfg.contentDirectory
        let todo = wanted.filter { f in
            guard let l = LocalFS.stat(root.appendingPathComponent(f.path)), l.size == f.size,
                  let r = state.files[f.path] else { return true }
            return !(r.size == l.size && r.mtime == l.mtime && r.sha256 == f.sha256)
        }
        tracker.update(force: true) {
            $0 = SyncProgress(phase: .downloading, bytesDone: 0, bytesTotal: todo.reduce(0) { $0 + $1.size },
                              filesDone: 0, filesTotal: todo.count)
        }
        defer { try? book.save() }
        let failed = todo.isEmpty ? [:] : try await downloadAll(todo, book: book, tracker: tracker)
        try book.save()
        if !failed.isEmpty { throw SyncError.filesFailed(failed) }
        tracker.update(force: true) { $0.phase = .done }
        return (todo.count, missing)
    }

    /// Deletes the Touch overlays in `directory`'s `games/` (Manifest.isTouchOverlay): the
    /// app's bundled one is used, and the engine would take a build-specific one from a
    /// content server over it. Returns the file names removed.
    @discardableResult
    public static func removeTouchOverlays(in directory: URL) -> [String] {
        let games = directory.appendingPathComponent("games", isDirectory: true)
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: games.path) else { return [] }
        var removed: [String] = []
        for n in names.sorted() where Manifest.isTouchOverlay(path: "games/" + n) {
            if (try? fm.removeItem(at: games.appendingPathComponent(n))) != nil { removed.append(n) }
        }
        return removed
    }

    // MARK: Manifest

    /// The manifest less its Touch overlays, which are never fetched.
    private func fetchManifest() async throws -> (Manifest, Bool) {
        let (m, cached) = try await fetchRawManifest()
        return (m.withoutTouchOverlays(), cached)
    }

    private func fetchRawManifest() async throws -> (Manifest, Bool) {
        var req = URLRequest(url: configuration.manifestURL)
        let cached = (try? Data(contentsOf: manifestCache)).flatMap { try? Manifest.decode($0) }
        if let cached { req.setValue("\"\(cached.id)\"", forHTTPHeaderField: "If-None-Match") }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 304, let cached { return (cached, true) }
        guard status == 200 else { throw SyncError.manifestHTTP(status) }
        let m = try Manifest.decode(data)
        try? data.write(to: manifestCache, options: .atomic)
        return (m, false)
    }

    // MARK: Verify

    private func verifyAll(_ files: [Manifest.File], book: StateBook, tracker: ProgressTracker<SyncProgress>) async throws -> [Manifest.File] {
        let root = configuration.contentDirectory
        let width = max(2, min(ProcessInfo.processInfo.activeProcessorCount, 8))
        return try await withThrowingTaskGroup(of: Manifest.File?.self) { group in
            var bad: [Manifest.File] = []
            var it = files.makeIterator()
            func next() -> Bool {
                guard let f = it.next() else { return false }
                group.addTask {
                    try Task.checkCancellation()
                    let url = root.appendingPathComponent(f.path)
                    let hex = (try? SHA256File.hex(of: url)) ?? ""
                    tracker.update { $0.filesDone += 1; $0.bytesDone += f.size }
                    guard hex == f.sha256, let st = LocalFS.stat(url) else { return f }
                    book.record(f.path, .init(size: st.size, sha256: hex, mtime: st.mtime))
                    return nil
                }
                return true
            }
            for _ in 0..<width where next() {}
            while let r = try await group.next() {
                if let r { bad.append(r) }
                _ = next()
            }
            return bad
        }
    }

    // MARK: Download

    private func downloadAll(_ files: [Manifest.File], book: StateBook, tracker: ProgressTracker<SyncProgress>) async throws -> [String: String] {
        let width = max(configuration.concurrency, 1)
        return try await withThrowingTaskGroup(of: (String, String?).self) { group in
            var failed: [String: String] = [:]
            var it = files.makeIterator()
            func next() -> Bool {
                guard let f = it.next() else { return false }
                group.addTask {
                    do {
                        try await self.fetchWithRetries(f, book: book, tracker: tracker)
                        tracker.update { $0.filesDone += 1 }
                        return (f.path, nil)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        tracker.update { $0.filesFailed += 1 }
                        return (f.path, String(describing: error))
                    }
                }
                return true
            }
            for _ in 0..<width where next() {}
            while let r = try await group.next() {
                if let err = r.1 { failed[r.0] = err }
                _ = next()
            }
            return failed
        }
    }

    private func fetchWithRetries(_ f: Manifest.File, book: StateBook, tracker: ProgressTracker<SyncProgress>) async throws {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                try await fetchOnce(f, book: book, tracker: tracker)
                return
            } catch {
                if Task.isCancelled { throw CancellationError() }
                attempt += 1
                if attempt > configuration.retries { throw error }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000)
            }
        }
    }

    /// Partials are named by content hash plus a hash of the path, so two paths with the
    /// same content never share one, and a resumed partial is always the right content.
    private func partialURL(_ f: Manifest.File) -> URL {
        let ph = SHA256File.hex(SHA256.hash(data: Data(f.path.utf8))).prefix(12)
        return partialDir.appendingPathComponent("\(f.sha256)-\(ph)")
    }

    private func fetchOnce(_ f: Manifest.File, book: StateBook, tracker: ProgressTracker<SyncProgress>) async throws {
        let fm = FileManager.default
        let partial = partialURL(f)
        let final = configuration.contentDirectory.appendingPathComponent(f.path)

        var existing = LocalFS.size(partial) ?? -1
        if existing > f.size {
            try? fm.removeItem(at: partial)
            existing = -1
        }
        if existing < 0 {
            guard fm.createFile(atPath: partial.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: partial.path])
            }
            existing = 0
        }

        var hasher = SHA256()
        if existing > 0 { try SHA256File.update(&hasher, from: partial, upTo: existing) }
        var credited = existing
        tracker.update { $0.bytesDone += existing }
        let onBytes: @Sendable (Int64) -> Void = { n in tracker.update { $0.bytesDone += n } }

        var digest: String
        var got: Int64
        if existing == f.size {
            digest = SHA256File.hex(hasher.finalize())
            got = existing
        } else {
            let handle = try FileHandle(forWritingTo: partial)
            defer { try? handle.close() }
            try handle.seek(toOffset: UInt64(existing))
            var req = URLRequest(url: configuration.dataURL.appendingPathComponent(f.path))
            if existing > 0 { req.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range") }
            let receiver = FileReceiver(path: f.path, handle: handle, hasher: hasher, offset: existing, onBytes: onBytes)
            let task = session.dataTask(with: req)
            task.delegate = receiver
            do {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                        receiver.continuation = c
                        task.resume()
                    }
                } onCancel: {
                    task.cancel()
                }
            } catch {
                tracker.update { $0.bytesDone -= receiver.offset + receiver.received }
                switch error {
                case DownloadError.httpStatus(_, 416), DownloadError.badRange:
                    try? fm.removeItem(at: partial)
                default:
                    break
                }
                throw error
            }
            got = receiver.offset + receiver.received
            credited = got
            digest = SHA256File.hex(receiver.hasher.finalize())
        }

        guard got == f.size, digest == f.sha256 else {
            try? fm.removeItem(at: partial)
            tracker.update { $0.bytesDone -= credited }
            if got != f.size { throw DownloadError.sizeMismatch(path: f.path, expected: f.size, got: got) }
            throw DownloadError.hashMismatch(path: f.path, expected: f.sha256, got: digest)
        }
        try LocalFS.moveIntoPlace(partial, final)
        if let st = LocalFS.stat(final) {
            book.record(f.path, .init(size: st.size, sha256: f.sha256, mtime: st.mtime))
        }
    }

    private func excludeFromBackup(_ url: URL) {
        var u = url
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }
}

/// Progress counters shared by every download, with the callback throttled to five a
/// second unless forced.
final class ProgressTracker<P: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var p: P
    private var last: TimeInterval = 0
    private let callback: (@Sendable (P) -> Void)?

    init(_ initial: P, callback: (@Sendable (P) -> Void)?) {
        p = initial
        self.callback = callback
    }

    func update(force: Bool = false, _ body: (inout P) -> Void) {
        lock.lock()
        body(&p)
        let now = ProcessInfo.processInfo.systemUptime
        var emit: P?
        if force || now - last >= 0.2 {
            last = now
            emit = p
        }
        lock.unlock()
        if let emit { callback?(emit) }
    }
}

/// The sync state, saved at most every two seconds while files complete, so a killed
/// sync loses little and the next one does not hash what this one already wrote.
final class StateBook: @unchecked Sendable {
    private let lock = NSLock()
    private var state: SyncState
    private let url: URL
    private var lastSave: TimeInterval = 0

    init(url: URL, state: SyncState) {
        self.url = url
        self.state = state
    }

    func snapshot() -> SyncState {
        lock.lock(); defer { lock.unlock() }
        return state
    }

    func update(_ body: (inout SyncState) -> Void) {
        lock.lock(); defer { lock.unlock() }
        body(&state)
    }

    func record(_ path: String, _ r: SyncState.Record) {
        lock.lock(); defer { lock.unlock() }
        state.files[path] = r
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastSave >= 2 {
            lastSave = now
            try? state.save(to: url)
        }
    }

    func save() throws {
        lock.lock(); defer { lock.unlock() }
        lastSave = ProcessInfo.processInfo.systemUptime
        try state.save(to: url)
    }
}
