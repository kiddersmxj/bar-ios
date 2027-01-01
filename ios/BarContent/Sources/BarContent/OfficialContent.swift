import CryptoKit
import Foundation

/// Where BAR's own content comes from and where it goes (docs/cross-play.md, Content
/// from BAR's mirrors; docs/content.md, Official rooms).
public struct OfficialConfiguration: @unchecked Sendable {
    /// BAR's game repo on its rapid CDN, as `repos-cdn.beyondallreason.dev/repos.gz`
    /// lists it: `versions.gz`, `packages/<hash>.sdp`, `pool/xx/yyyy.gz` under it.
    public var rapidRepo = URL(string: "https://repos-cdn.beyondallreason.dev/byar")!
    /// BAR's file search, the `PRD_HTTP_SEARCH_URL` its launcher gives pr-downloader.
    public var mapSearch = URL(string: "https://files-cdn.beyondallreason.dev/find")!
    /// Schemes a map entry's mirror URLs may use. Only a test points this at plain http,
    /// for a fake mirror on loopback.
    public var mirrorSchemes: Set<String> = ["https"]
    /// A data dir the engine reads, where `packages/`, `pool/` and `maps/` are written:
    /// the engine's write dir on the phone. Not our server's content dir, whose syncer
    /// deletes what its manifest does not list.
    public var dataDirectory: URL
    /// The engine's other data dirs (our server's content dir). A game package there counts
    /// as present, and their pool files are hard linked rather than fetched.
    public var otherDataDirectories: [URL] = []
    /// Index, partial downloads. Defaults to `<dataDirectory>/.bar-official`.
    public var stateDirectory: URL
    public var concurrency = 12
    public var retries = 4
    /// Left free on the volume after the download, beyond its estimated size.
    public var reserveBytes: Int64 = 500_000_000
    /// Free bytes on the volume holding a directory; nil when unknown (no check).
    public var freeSpace: @Sendable (URL) -> Int64? = { OfficialConfiguration.volumeFree($0) }
    public var session: URLSessionConfiguration

    public init(dataDirectory: URL, otherDataDirectories: [URL] = [], stateDirectory: URL? = nil) {
        self.dataDirectory = dataDirectory
        self.otherDataDirectories = otherDataDirectories
        self.stateDirectory = stateDirectory ?? dataDirectory.appendingPathComponent(".bar-official", isDirectory: true)
        let s = URLSessionConfiguration.default
        s.requestCachePolicy = .reloadIgnoringLocalCacheData
        s.urlCache = nil
        s.timeoutIntervalForRequest = 60
        s.waitsForConnectivity = false
        self.session = s
    }

    public static func volumeFree(_ dir: URL) -> Int64? {
        var u = dir
        while !FileManager.default.fileExists(atPath: u.path), u.pathComponents.count > 1 {
            u = u.deletingLastPathComponent()
        }
        let v = try? u.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
        if let n = v?.volumeAvailableCapacityForImportantUsage, n > 0 { return n }
        return v?.volumeAvailableCapacity.map(Int64.init)
    }
}

public struct OfficialProgress: Sendable, Equatable {
    public enum Phase: String, Sendable { case index, package, map, linking, game, done }
    public var phase: Phase = .index
    /// Bytes received, and the total: exact for a map, estimated for a game's pool files
    /// (set to the real figure once they are all in).
    public var bytesDone: Int64 = 0
    public var bytesTotal: Int64 = 0
    public var filesDone = 0
    public var filesTotal = 0
    public var filesFailed = 0

    public init(phase: Phase = .index, bytesDone: Int64 = 0, bytesTotal: Int64 = 0,
                filesDone: Int = 0, filesTotal: Int = 0, filesFailed: Int = 0) {
        self.phase = phase; self.bytesDone = bytesDone; self.bytesTotal = bytesTotal
        self.filesDone = filesDone; self.filesTotal = filesTotal; self.filesFailed = filesFailed
    }

    /// 0 to 1 for a progress bar, by bytes; never 1 before the end.
    public var fraction: Double {
        if phase == .done { return 1 }
        guard bytesTotal > 0 else { return 0 }
        return min(Double(bytesDone) / Double(bytesTotal), 0.99)
    }
}

public enum OfficialError: Error, CustomStringConvertible, Equatable {
    case http(String, Int)
    case gameNotFound(String)
    case mapNotFound(String)
    case badMapEntry(String)
    case noSpace(needed: Int64, free: Int64)
    case mapMismatch(String)
    case filesFailed([String: String])

    public var description: String {
        switch self {
        case .http(let what, let s): return "\(what): HTTP \(s)"
        case .gameNotFound(let n): return "BAR's rapid repo does not list \(n)"
        case .mapNotFound(let n): return "BAR's map mirror does not have \(n)"
        case .badMapEntry(let n): return "BAR's map mirror gave an unusable entry for \(n)"
        case .noSpace(let need, let free):
            return String(format: "Needs about %.1f GB free, the phone has %.1f GB", Double(need) / 1e9, Double(free) / 1e9)
        case .mapMismatch(let s): return "map download did not match the mirror: \(s)"
        case .filesFailed(let f):
            let some = f.sorted { $0.key < $1.key }.prefix(5).map { "\($0.key): \($0.value)" }
            return "\(f.count) game files failed: " + some.joined(separator: "; ")
        }
    }
}

public struct OfficialReport: Sendable {
    public var gameHash: String?
    public var poolPresent = 0
    public var poolLinked = 0
    public var poolFetched = 0
    public var poolBytes: Int64 = 0
    public var mapFile: String?
    public var mapBytes: Int64 = 0
    public var seconds: Double = 0
}

/// A map as BAR's file search lists it.
public struct MirrorFile: Codable, Equatable, Sendable {
    public var filename: String
    public var springname: String
    public var md5: String
    public var category: String
    public var size: Int64
    public var mirrors: [String]

    /// The entry for an exact map name out of a `find` reply: same name first, then the
    /// same name in another case (the engine matches archive names case-blind).
    public static func pick(_ name: String, from data: Data) throws -> MirrorFile? {
        let all = try JSONDecoder().decode([MirrorFile].self, from: data).filter { $0.category == "map" }
        return all.first { $0.springname == name }
            ?? all.first { $0.springname.lowercased() == name.lowercased() }
    }

    /// A plain file name, nothing that could climb out of `maps/`.
    var safeFilename: Bool {
        !filename.isEmpty && !filename.hasPrefix(".") && !filename.contains("/") && !filename.contains("\\")
            && Rapid.isMD5(md5) && size > 0
    }
}

/// What a game needs before it can be fetched.
public struct GamePlan: Sendable {
    public var version: Rapid.Version
    public var entries: Int
    public var pool: Rapid.PoolPlan
    /// The `.sdp` as served (gzip), written last.
    var sdp: Data
}

/// Downloads the exact game and map a BAR room uses from BAR's own mirrors into a data
/// dir the engine reads: the rapid game as `packages/<hash>.sdp` plus the pool files it
/// names that are not already there, and the map archive into `maps/`. One call at a
/// time per data dir. Cancel by cancelling the task; partial files stay and the next call
/// resumes them.
public final class OfficialContent: @unchecked Sendable {
    public let configuration: OfficialConfiguration
    private let session: URLSession
    private let lock = NSLock()
    private var index: Index
    /// Game name to package hash from the other data dirs' `versions.gz`, read once.
    private var otherVersions: [String: String]?

    struct Index: Codable {
        var games: [String: String] = [:]
        var maps: [String: String] = [:]
    }

    public init(configuration: OfficialConfiguration) {
        self.configuration = configuration
        let s = configuration.session.copy() as! URLSessionConfiguration
        s.httpMaximumConnectionsPerHost = max(configuration.concurrency, 1)
        session = URLSession(configuration: s)
        let url = configuration.stateDirectory.appendingPathComponent("index.json")
        index = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Index.self, from: $0) } ?? Index()
    }

    deinit { session.finishTasksAndInvalidate() }

    private var indexURL: URL { configuration.stateDirectory.appendingPathComponent("index.json") }
    private var partialDir: URL { configuration.stateDirectory.appendingPathComponent("partial", isDirectory: true) }
    private var data: URL { configuration.dataDirectory }

    // MARK: Present

    /// Whether the game's package is in a data dir: one this downloader finished (its
    /// `.sdp` is written only once every pool file is in), or one our server's content dir
    /// holds by the name in its `versions.gz`.
    public func has(game name: String) -> Bool {
        let fm = FileManager.default
        lock.lock()
        let mine = index.games[name]
        lock.unlock()
        if let h = mine, fm.fileExists(atPath: data.appendingPathComponent(Rapid.packagePath(h)).path) { return true }
        guard let h = otherVersionHash(name) else { return false }
        return configuration.otherDataDirectories.contains {
            fm.fileExists(atPath: $0.appendingPathComponent(Rapid.packagePath(h)).path)
        }
    }

    /// Whether a map this downloader fetched is still there. Maps in our server's content dir
    /// are known by their name only to our own lobby data, so the caller asks that too.
    public func has(map name: String) -> Bool {
        lock.lock()
        let file = index.maps[name]
        lock.unlock()
        guard let file else { return false }
        return FileManager.default.fileExists(atPath: data.appendingPathComponent("maps/\(file)").path)
    }

    /// The archive of a map this downloader fetched, when it is still there.
    public func mapFile(named name: String) -> URL? {
        lock.lock()
        let file = index.maps[name]
        lock.unlock()
        guard let file else { return nil }
        let url = data.appendingPathComponent("maps/\(file)")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func otherVersionHash(_ name: String) -> String? {
        lock.lock()
        if let v = otherVersions { lock.unlock(); return v[name] }
        lock.unlock()
        var map: [String: String] = [:]
        for dir in configuration.otherDataDirectories {
            let rapid = dir.appendingPathComponent("rapid", isDirectory: true)
            guard let e = FileManager.default.enumerator(atPath: rapid.path) else { continue }
            while let sub = e.nextObject() as? String {
                guard sub.hasSuffix("versions.gz"), let gz = try? Data(contentsOf: rapid.appendingPathComponent(sub)),
                      let raw = try? Gzip.decompress(gz) else { continue }
                for v in Rapid.parseVersions(String(decoding: raw, as: UTF8.self)) where map[v.name] == nil {
                    map[v.name] = v.hash
                }
            }
        }
        lock.lock()
        otherVersions = map
        lock.unlock()
        return map[name]
    }

    // MARK: Plan

    /// Looks the game up in BAR's `versions.gz`, fetches its package and works out which
    /// pool files are missing. Writes only the `versions.gz` copy.
    public func plan(game name: String) async throws -> GamePlan {
        let vurl = configuration.rapidRepo.appendingPathComponent("versions.gz")
        let gz = try await get(vurl, what: "versions.gz")
        let local = data.appendingPathComponent("rapid/\(configuration.rapidRepo.host ?? "rapid")\(configuration.rapidRepo.path)/versions.gz")
        try? FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? gz.write(to: local, options: .atomic)
        let versions = Rapid.parseVersions(String(decoding: try Gzip.decompress(gz), as: UTF8.self))
        guard let v = Rapid.find(name, in: versions) else { throw OfficialError.gameNotFound(name) }
        let sdp = try await get(configuration.rapidRepo.appendingPathComponent(Rapid.packagePath(v.hash)), what: "\(v.hash).sdp")
        let entries = try Rapid.parseSdp(try Gzip.decompress(sdp))
        let fm = FileManager.default
        let root = data
        let others = configuration.otherDataDirectories
        let pool = Rapid.plan(entries, present: { fm.fileExists(atPath: root.appendingPathComponent(Rapid.poolPath($0)).path) },
                              elsewhere: { md5 in
                                  others.lazy.map { $0.appendingPathComponent(Rapid.poolPath(md5)) }
                                      .first { fm.fileExists(atPath: $0.path) }
                              })
        return GamePlan(version: v, entries: entries.count, pool: pool, sdp: sdp)
    }

    /// The game name a rapid tag points at now (`byar:test`: BAR's current build), from
    /// BAR's `versions.gz`.
    public func currentGame(tag: String = "byar:test") async throws -> String {
        let gz = try await get(configuration.rapidRepo.appendingPathComponent("versions.gz"), what: "versions.gz")
        let versions = Rapid.parseVersions(String(decoding: try Gzip.decompress(gz), as: UTF8.self))
        guard let v = versions.first(where: { $0.tag == tag }) else { throw OfficialError.gameNotFound(tag) }
        return v.name
    }

    /// The map's entry in BAR's file search.
    public func find(map name: String) async throws -> MirrorFile {
        var c = URLComponents(url: configuration.mapSearch, resolvingAgainstBaseURL: false)!
        c.queryItems = [URLQueryItem(name: "category", value: "map"), URLQueryItem(name: "springname", value: name)]
        let body = try await get(c.url!, what: "map search")
        guard let f = try MirrorFile.pick(name, from: body) else { throw OfficialError.mapNotFound(name) }
        guard f.safeFilename, !f.mirrors.isEmpty else { throw OfficialError.badMapEntry(name) }
        return f
    }

    // MARK: Fetch

    /// Fetches whatever of the room's game and map is missing. Either may be nil. Checks
    /// the free space before writing anything but the `versions.gz` copy.
    @discardableResult
    public func ensure(game: String?, map: String?, progress: (@Sendable (OfficialProgress) -> Void)? = nil) async throws -> OfficialReport {
        let started = Date()
        let fm = FileManager.default
        try fm.createDirectory(at: partialDir, withIntermediateDirectories: true)
        excludeFromBackup(configuration.stateDirectory)
        let tracker = ProgressTracker(OfficialProgress(), callback: progress)
        var report = OfficialReport()

        tracker.update(force: true) { $0.phase = .index }
        var gamePlan: GamePlan?
        if let game, !has(game: game) {
            tracker.update(force: true) { $0.phase = .package }
            gamePlan = try await plan(game: game)
        }
        var mapFile: MirrorFile?
        if let map, !has(map: map) {
            mapFile = try await find(map: map)
        }

        let needed = (gamePlan?.pool.estimatedBytes ?? 0) + (mapFile?.size ?? 0)
        if needed > 0, let free = configuration.freeSpace(data), free < needed + configuration.reserveBytes {
            throw OfficialError.noSpace(needed: needed + configuration.reserveBytes, free: free)
        }

        if let m = mapFile, let name = map {
            tracker.update(force: true) {
                $0 = OfficialProgress(phase: .map, bytesTotal: m.size, filesTotal: 1)
            }
            try await fetchMap(m, tracker: tracker)
            record { $0.maps[name] = m.filename }
            report.mapFile = m.filename
            report.mapBytes = m.size
        }

        if let p = gamePlan, let name = game {
            report.gameHash = p.version.hash
            report.poolPresent = p.pool.present.count
            tracker.update(force: true) {
                $0 = OfficialProgress(phase: .linking, filesTotal: p.pool.link.count)
            }
            var fetch = p.pool.fetch
            for (md5, from) in p.pool.link.sorted(by: { $0.key < $1.key }) {
                try Task.checkCancellation()
                if place(from: from, md5: md5) { report.poolLinked += 1 } else { fetch.append(md5) }
                tracker.update { $0.filesDone += 1 }
            }
            tracker.update(force: true) {
                $0 = OfficialProgress(phase: .game, bytesTotal: p.pool.estimatedBytes, filesTotal: fetch.count)
            }
            let (failed, bytes) = try await fetchPool(fetch, tracker: tracker)
            report.poolFetched = fetch.count - failed.count
            report.poolBytes = bytes
            if !failed.isEmpty { throw OfficialError.filesFailed(failed) }
            // The package last: while it is missing the engine cannot see a half game.
            let sdpURL = data.appendingPathComponent(Rapid.packagePath(p.version.hash))
            let tmp = partialDir.appendingPathComponent("\(p.version.hash).sdp")
            try p.sdp.write(to: tmp, options: .atomic)
            try LocalFS.moveIntoPlace(tmp, sdpURL)
            record { $0.games[name] = p.version.hash }
        }

        report.seconds = Date().timeIntervalSince(started)
        tracker.update(force: true) {
            $0.phase = .done
            $0.bytesTotal = $0.bytesDone
        }
        return report
    }

    /// A pool file from another data dir: a hard link, else a copy, checked by name only
    /// (our server's syncer verified it). False when neither worked.
    private func place(from: URL, md5: String) -> Bool {
        let to = data.appendingPathComponent(Rapid.poolPath(md5))
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        if link(from.path, to.path) == 0 || errno == EEXIST { return true }
        return (try? FileManager.default.copyItem(at: from, to: to)) != nil
    }

    private func fetchPool(_ md5s: [String], tracker: ProgressTracker<OfficialProgress>) async throws -> ([String: String], Int64) {
        let width = max(configuration.concurrency, 1)
        return try await withThrowingTaskGroup(of: (String, String?, Int64).self) { group in
            var failed: [String: String] = [:]
            var bytes: Int64 = 0
            var it = md5s.makeIterator()
            func next() -> Bool {
                guard let md5 = it.next() else { return false }
                group.addTask {
                    do {
                        let n = try await self.withRetries { try await self.fetchPoolFile(md5, tracker: tracker) }
                        tracker.update { $0.filesDone += 1 }
                        return (md5, nil, n)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        tracker.update { $0.filesFailed += 1 }
                        return (md5, String(describing: error), 0)
                    }
                }
                return true
            }
            for _ in 0..<width where next() {}
            while let r = try await group.next() {
                if let e = r.1 { failed[r.0] = e }
                bytes += r.2
                _ = next()
            }
            return (failed, bytes)
        }
    }

    /// One pool file: downloaded to a partial, its decompressed MD5 checked against its
    /// name, then renamed into the pool. Returns the bytes on disk.
    private func fetchPoolFile(_ md5: String, tracker: ProgressTracker<OfficialProgress>) async throws -> Int64 {
        let path = Rapid.poolPath(md5)
        let partial = partialDir.appendingPathComponent("\(md5).gz")
        let size = try await download(configuration.rapidRepo.appendingPathComponent(path), to: partial, label: path, tracker: tracker)
        let got = (try? Gzip.contentsMD5(of: partial).md5) ?? "unreadable"
        guard got == md5 else {
            try? FileManager.default.removeItem(at: partial)
            tracker.update { $0.bytesDone -= size }
            throw DownloadError.hashMismatch(path: path, expected: md5, got: got)
        }
        try LocalFS.moveIntoPlace(partial, data.appendingPathComponent(path))
        return size
    }

    private func fetchMap(_ m: MirrorFile, tracker: ProgressTracker<OfficialProgress>) async throws {
        let partial = partialDir.appendingPathComponent("map-\(m.md5.lowercased())")
        var lastError: Error = OfficialError.badMapEntry(m.springname)
        for mirror in m.mirrors {
            guard let url = URL(string: mirror), configuration.mirrorSchemes.contains(url.scheme ?? "") else { continue }
            do {
                try await withRetries {
                    let size = try await self.download(url, to: partial, label: m.filename, tracker: tracker)
                    let md5 = try MD5File.hex(of: partial)
                    guard size == m.size, md5 == m.md5.lowercased() else {
                        try? FileManager.default.removeItem(at: partial)
                        tracker.update { $0.bytesDone -= size }
                        throw OfficialError.mapMismatch("\(m.filename): \(size) bytes md5 \(md5), mirror says \(m.size) \(m.md5)")
                    }
                }
                try LocalFS.moveIntoPlace(partial, data.appendingPathComponent("maps/\(m.filename)"))
                tracker.update { $0.filesDone = 1 }
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: HTTP

    private func get(_ url: URL, what: String) async throws -> Data {
        let (body, resp) = try await session.data(from: url)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw OfficialError.http(what, status) }
        return body
    }

    private func withRetries<T>(_ body: () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await body()
            } catch {
                if Task.isCancelled { throw CancellationError() }
                attempt += 1
                if attempt > configuration.retries { throw error }
                try await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000)
            }
        }
    }

    /// Streams `url` onto the end of `partial`, resuming with a Range request when part of
    /// it is there. Returns the partial's full size.
    private func download(_ url: URL, to partial: URL, label: String, tracker: ProgressTracker<OfficialProgress>) async throws -> Int64 {
        let fm = FileManager.default
        var existing = LocalFS.size(partial) ?? -1
        if existing < 0 {
            guard fm.createFile(atPath: partial.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: partial.path])
            }
            existing = 0
        }
        tracker.update { $0.bytesDone += existing }
        let handle = try FileHandle(forWritingTo: partial)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(existing))
        var req = URLRequest(url: url)
        if existing > 0 { req.setValue("bytes=\(existing)-", forHTTPHeaderField: "Range") }
        let receiver = FileReceiver(path: label, handle: handle, hasher: .init(), offset: existing,
                                    onBytes: { n in tracker.update { $0.bytesDone += n } })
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
                // A partial longer than the file, or a range the server will not serve.
                try? fm.removeItem(at: partial)
            default:
                break
            }
            throw error
        }
        return receiver.offset + receiver.received
    }

    private func record(_ body: (inout Index) -> Void) {
        lock.lock()
        body(&index)
        let snapshot = index
        lock.unlock()
        try? FileManager.default.createDirectory(at: configuration.stateDirectory, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: indexURL, options: .atomic) }
    }

    private func excludeFromBackup(_ url: URL) {
        var u = url
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
    }
}
