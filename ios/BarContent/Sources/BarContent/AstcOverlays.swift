import CAstc
import CryptoKit
import Foundation

/// Where the phone's converted textures go and how they are made.
public struct AstcConfiguration: Sendable {
    /// The engine's write dir: overlays land in its `games/`, work files in `.bar-astc/`.
    public var writeDirectory: URL
    /// Other data dirs the engine reads (a content server's copy). Their games and maps
    /// are converted too; an overlay one of them already holds is never made here.
    public var otherDataDirectories: [URL] = []
    /// astcenc worker threads for each texture.
    public var threads = 2
    public var stateDirectory: URL

    public init(writeDirectory: URL, otherDataDirectories: [URL] = [], stateDirectory: URL? = nil) {
        self.writeDirectory = writeDirectory
        self.otherDataDirectories = otherDataDirectories
        self.stateDirectory = stateDirectory ?? writeDirectory.appendingPathComponent(".bar-astc", isDirectory: true)
    }
}

/// One piece of work: BAR's textures for every BAR build on the phone, or one map.
public enum AstcJob: Sendable, Equatable, CustomStringConvertible {
    case game
    case map(URL)

    public var description: String {
        switch self {
        case .game: return "BAR's textures"
        case .map(let u): return "map \(u.lastPathComponent)"
        }
    }
}

public struct AstcProgress: Sendable, Equatable {
    public var job: String
    public var done = 0
    public var total = 0
    public var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }
}

public struct AstcReport: Sendable {
    public var converted = 0
    public var reused = 0
    public var skipped = 0
    public var overlay: URL?
    public var overlayName = ""
    public var seconds = 0.0
}

public enum AstcError: Error, CustomStringConvertible {
    case noSpace(needed: Int64)
    case unreadable(String)
    case convertFailed(String)

    public var description: String {
        switch self {
        case .noSpace(let n): return String(format: "needs about %.0f MB free", Double(n) / 1e6)
        case .unreadable(let what): return "cannot read \(what)"
        case .convertFailed(let what): return "ddsastc failed on \(what)"
        }
    }
}

/// Converts the DXT textures of BAR and of each map to ASTC on the phone, as
/// content/astc does on a server, and writes the same overlays the engine mounts
/// (docs/graphics.md, Textures converted on the phone):
///
/// - `games/bar-astc.sdz`, "Beyond All Reason ASTC": every DXT texture under
///   `unittextures/`, `luaui/` and `icons/` of each BAR build on the phone, stored as
///   `md5/<MD5>/<path>`, MD5 of the DXT file (`build-textures --any-build`). A new build
///   converts only the textures it changed; the rest are copied from the old archive.
/// - `games/<map>_astc.sdz`, "<map name> ASTC": the map's DXT DDS files and its SMF
///   minimap, with `overlayChecksum` the map archive's checksum as the engine computes
///   it (`build-maps`).
///
/// Each texture is converted on its own and kept in `.bar-astc/work/` until its overlay
/// is finished, so a job stopped by a kill or a cancel resumes where it was. An overlay
/// is written beside the games dir and renamed in, so the engine never sees half of one.
public final class AstcOverlays: @unchecked Sendable {
    public let configuration: AstcConfiguration
    static let halve: Int32 = 1
    static let preset: Int32 = 1   // medium
    static let prefixes = ["unittextures/", "luaui/", "icons/"]
    static let minimapSize = 699_048
    static let minimapName = "astc-overlay/minimap.dds"
    public static let gameOverlayFile = "bar-astc.sdz"

    struct State: Codable {
        /// Game texture keys (MD5 and flip) ddsastc skipped: not 2D DXT.
        var skipped: Set<String> = []
        /// Map archive file name to the size and mtime its overlay was made from, or
        /// that it needs none.
        var maps: [String: MapRecord] = [:]
    }

    struct MapRecord: Codable, Equatable {
        var size: Int64
        var mtime: Int64
        var overlay: String?
    }

    private let lock = NSLock()
    private var state: State
    private let fm = FileManager.default

    public init(configuration: AstcConfiguration) {
        self.configuration = configuration
        let url = configuration.stateDirectory.appendingPathComponent("state.json")
        state = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private var games: URL { configuration.writeDirectory.appendingPathComponent("games", isDirectory: true) }
    private var stateURL: URL { configuration.stateDirectory.appendingPathComponent("state.json") }

    private func saveState() {
        lock.lock()
        let s = state
        lock.unlock()
        try? fm.createDirectory(at: configuration.stateDirectory, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: stateURL, options: .atomic) }
    }

    /// Whether another data dir holds an overlay of this file name (the content server's).
    func providedElsewhere(_ file: String) -> Bool {
        configuration.otherDataDirectories.contains {
            fm.fileExists(atPath: $0.appendingPathComponent("games/\(file)").path)
        }
    }

    /// Deletes the phone's own overlays that another data dir now also holds, so the
    /// engine never sees two archives of one name. Returns the files removed.
    @discardableResult
    public func removeShadowed() -> [String] {
        guard let list = try? fm.contentsOfDirectory(atPath: games.path) else { return [] }
        var gone: [String] = []
        for f in list where f.hasSuffix("astc.sdz") && providedElsewhere(f) {
            if (try? fm.removeItem(at: games.appendingPathComponent(f))) != nil { gone.append(f) }
        }
        if !gone.isEmpty {
            lock.lock()
            for (k, v) in state.maps where gone.contains(v.overlay ?? "") { state.maps[k] = nil }
            lock.unlock()
            saveState()
        }
        return gone
    }

    // MARK: What is left

    /// The work still to do, cheapest to find first. Reads package lists and archive
    /// directories only; nothing is hashed or converted.
    public func pendingJobs() -> [AstcJob] {
        var jobs: [AstcJob] = []
        if let plan = try? gamePlan(), plan.needsWrite { jobs.append(.game) }
        for m in mapArchives() where mapNeedsWork(m) { jobs.append(.map(m)) }
        return jobs
    }

    /// The work a game on this map waits for: BAR's textures, and the map's own when its
    /// archive is given. Other maps are left out, so a game never waits for them.
    public func pendingJobs(forMap archive: URL?) -> [AstcJob] {
        var jobs: [AstcJob] = []
        if let plan = try? gamePlan(), plan.needsWrite { jobs.append(.game) }
        if let archive, mapNeedsWork(archive) { jobs.append(.map(archive)) }
        return jobs
    }

    public func run(_ job: AstcJob, progress: ((AstcProgress) -> Void)? = nil,
                    isCancelled: () -> Bool = { false }) throws -> AstcReport {
        switch job {
        case .game: return try buildGame(progress: progress, isCancelled: isCancelled)
        case .map(let url): return try buildMap(url, progress: progress, isCancelled: isCancelled)
        }
    }

    // MARK: BAR

    struct GameTexture { let key: String; let md5: String; let path: String }

    struct GamePlan {
        var builds: [String] = []
        var textures: [GameTexture] = []
        var existing: Set<String> = []
        var existingBuilds: String?
        var skipped = 0
        var provided = false
        var needsWrite: Bool {
            guard !provided, !textures.isEmpty else { return false }
            return Set(textures.map(\.key)) != existing || existingBuilds != builds.joined(separator: ", ")
        }
    }

    /// Every BAR build whose package is in a data dir, by name, with its `.sdp`.
    func barPackages() -> [(name: String, sdp: URL)] {
        var out: [String: URL] = [:]
        for dir in [configuration.writeDirectory] + configuration.otherDataDirectories {
            let rapid = dir.appendingPathComponent("rapid", isDirectory: true)
            guard let e = fm.enumerator(atPath: rapid.path) else { continue }
            while let sub = e.nextObject() as? String {
                guard sub.hasSuffix("versions.gz"), let gz = try? Data(contentsOf: rapid.appendingPathComponent(sub)),
                      let raw = try? Gzip.decompress(gz) else { continue }
                for v in Rapid.parseVersions(String(decoding: raw, as: UTF8.self))
                where v.name.hasPrefix("Beyond All Reason ") && out[v.name] == nil {
                    for d in [configuration.writeDirectory] + configuration.otherDataDirectories {
                        let sdp = d.appendingPathComponent(Rapid.packagePath(v.hash))
                        if fm.fileExists(atPath: sdp.path) { out[v.name] = sdp; break }
                    }
                }
            }
        }
        return out.keys.sorted().map { ($0, out[$0]!) }
    }

    func gamePlan() throws -> GamePlan {
        var p = GamePlan()
        if providedElsewhere(Self.gameOverlayFile) { p.provided = true; return p }
        lock.lock()
        let skipped = state.skipped
        lock.unlock()
        var seen = Set<String>()
        for (name, sdp) in barPackages() {
            let version = String(name.dropFirst("Beyond All Reason ".count))
            // A build the content server made the exact overlay for needs none here.
            if providedElsewhere("bar-\(version)-astc.sdz") { continue }
            guard let gz = try? Data(contentsOf: sdp), let raw = try? Gzip.decompress(gz),
                  let entries = try? Rapid.parseSdp(raw) else { continue }
            p.builds.append(version)
            for e in entries {
                let low = Self.asciiLower(e.name)
                guard low.hasSuffix(".dds"), Self.prefixes.contains(where: { low.hasPrefix($0) }) else { continue }
                let key = "md5/\(e.md5)/\(low)"
                guard seen.insert(key).inserted else { continue }
                if skipped.contains(Self.workName(e.md5, flip: !low.contains("unitpics"))) { p.skipped += 1; continue }
                p.textures.append(GameTexture(key: key, md5: e.md5, path: low))
            }
        }
        p.textures.sort { $0.key < $1.key }
        let overlay = games.appendingPathComponent(Self.gameOverlayFile)
        if let z = try? ZipFile(url: overlay) {
            p.existing = Set(z.entries.map(\.path).filter { $0.hasPrefix("md5/") })
            if let m = z.entries.first(where: { $0.path == "modinfo.lua" }), let d = try? z.read(m) {
                let text = String(decoding: d, as: UTF8.self)
                if let r = text.range(of: "DXT textures of Beyond All Reason "),
                   let end = text[r.upperBound...].range(of: ", for iPhones") {
                    p.existingBuilds = String(text[r.upperBound..<end.lowerBound])
                }
            }
        }
        return p
    }

    func buildGame(progress: ((AstcProgress) -> Void)?, isCancelled: () -> Bool) throws -> AstcReport {
        let t0 = Date()
        var report = AstcReport(overlayName: "Beyond All Reason ASTC")
        let plan = try gamePlan()
        guard plan.needsWrite else { return report }
        let work = configuration.stateDirectory.appendingPathComponent("work/game", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let overlay = games.appendingPathComponent(Self.gameOverlayFile)
        let old = try? ZipFile(url: overlay)
        let oldEntries = Dictionary((old?.entries ?? []).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        try checkSpace(Int64(plan.textures.count) * 200_000)

        // Convert what neither the old archive nor the work dir has.
        var prog = AstcProgress(job: "BAR's textures", done: 0, total: plan.textures.count)
        var kept: [GameTexture] = []
        for t in plan.textures {
            if isCancelled() { throw CancellationError() }
            let flip = !t.path.contains("unitpics")
            let file = work.appendingPathComponent(Self.workName(t.md5, flip: flip))
            if oldEntries[t.key] != nil || fm.fileExists(atPath: file.path) {
                report.reused += 1
                kept.append(t)
            } else {
                guard let pool = poolFile(t.md5), let gz = try? Data(contentsOf: pool),
                      let dds = try? Gzip.decompress(gz) else { throw AstcError.unreadable("pool file of \(t.path)") }
                switch try convert(dds, flip: flip, to: file, what: t.path) {
                case true:
                    report.converted += 1
                    kept.append(t)
                case false:
                    report.skipped += 1
                    lock.lock(); state.skipped.insert(Self.workName(t.md5, flip: flip)); lock.unlock()
                    saveState()
                }
            }
            prog.done += 1
            progress?(prog)
        }
        if isCancelled() { throw CancellationError() }

        // The archive: modinfo, then every texture by key; old entries copied as stored.
        let tmp = configuration.stateDirectory.appendingPathComponent(Self.gameOverlayFile + ".tmp")
        let z = try ZipWriter(url: tmp)
        let modinfo = """
        -- Generated by the app's phone texture converter (content/astc/build-textures --any-build). Do not edit in the archive.
        -- A texture overlay for any BAR build: loaded only by an engine with ASTC in
        -- ArchiveOverlays that has no "Beyond All Reason <build> ASTC" for the game it runs.
        return {
        \tname = "Beyond All Reason ASTC",
        \tdescription = "ASTC copies of the DXT textures of Beyond All Reason \(plan.builds.joined(separator: ", ")), for iPhones without BC",
        \tmodtype = 0,
        \tdepend = {},
        }

        """
        try z.add("modinfo.lua", Data(modinfo.utf8))
        for t in kept.sorted(by: { Self.byteLess($0.key, $1.key) }) {
            let file = work.appendingPathComponent(Self.workName(t.md5, flip: !t.path.contains("unitpics")))
            if fm.fileExists(atPath: file.path) {
                try z.add(t.key, try Data(contentsOf: file))
            } else if let old, let e = oldEntries[t.key] {
                try z.addRaw(t.key, method: e.method, crc: e.crc, size: e.size, stored: old.data.subdata(in: try old.dataRange(e)))
            }
        }
        try z.finish()
        try install(tmp, as: overlay)
        try? fm.removeItem(at: work)
        report.overlay = overlay
        report.seconds = Date().timeIntervalSince(t0)
        return report
    }

    func poolFile(_ md5: String) -> URL? {
        for d in [configuration.writeDirectory] + configuration.otherDataDirectories {
            let u = d.appendingPathComponent(Rapid.poolPath(md5))
            if fm.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    // MARK: Maps

    /// Every map archive in the data dirs.
    public func mapArchives() -> [URL] {
        var out: [URL] = []
        var names = Set<String>()
        for dir in [configuration.writeDirectory] + configuration.otherDataDirectories {
            let maps = dir.appendingPathComponent("maps", isDirectory: true)
            for f in ((try? fm.contentsOfDirectory(atPath: maps.path)) ?? []).sorted() {
                let low = f.lowercased()
                guard low.hasSuffix(".sd7") || low.hasSuffix(".sdz"), !f.hasPrefix("."), names.insert(low).inserted else { continue }
                out.append(maps.appendingPathComponent(f))
            }
        }
        return out
    }

    static func overlayFile(for map: URL) -> String {
        map.deletingPathExtension().lastPathComponent.lowercased() + "_astc.sdz"
    }

    func record(_ url: URL) -> MapRecord? {
        guard let a = try? fm.attributesOfItem(atPath: url.path),
              let size = (a[.size] as? NSNumber)?.int64Value,
              let m = a[.modificationDate] as? Date else { return nil }
        return MapRecord(size: size, mtime: Int64(m.timeIntervalSince1970), overlay: nil)
    }

    func mapNeedsWork(_ url: URL) -> Bool {
        let file = Self.overlayFile(for: url)
        if providedElsewhere(file) { return false }
        guard let now = record(url) else { return false }
        lock.lock()
        let done = state.maps[url.lastPathComponent]
        lock.unlock()
        guard let done, done.size == now.size, done.mtime == now.mtime else { return true }
        if let o = done.overlay { return !fm.fileExists(atPath: games.appendingPathComponent(o).path) }
        return false
    }

    /// One file of a map archive, read in archive order.
    typealias ArchiveVisitor = (_ name: String, _ bytes: UnsafeRawBufferPointer) throws -> Void

    /// Visits every file of a .sd7 or .sdz as the engine lists it (directories and names
    /// it cannot read left out). Returns the names first so progress has a total.
    func readArchive(_ url: URL, names: ([String]) -> Void, visit: ArchiveVisitor) throws {
        if url.pathExtension.lowercased() == "sdz" {
            let z = try ZipFile(url: url)
            let files = z.entries.filter { !$0.isDirectory }
            names(files.map(\.path))
            for e in files {
                let d = try z.read(e)
                try d.withUnsafeBytes { try visit(e.path, $0) }
            }
            return
        }
        guard let a = bar7z_open(url.path) else { throw AstcError.unreadable(url.lastPathComponent) }
        defer { bar7z_close(a) }
        var list: [(UInt32, String)] = []
        var buf = [CChar](repeating: 0, count: 8192)
        for i in 0..<bar7z_count(a) where bar7z_is_dir(a, i) == 0 {
            let n = bar7z_name(a, i, &buf, buf.count)
            guard n > 0 else { continue }
            list.append((i, String(cString: buf)))
        }
        names(list.map(\.1))
        for (i, name) in list {
            var p: UnsafePointer<UInt8>?
            var size = 0
            guard bar7z_extract(a, i, &p, &size) == 0, let p else { throw AstcError.unreadable("\(name) in \(url.lastPathComponent)") }
            try visit(name, UnsafeRawBufferPointer(start: p, count: size))
        }
    }

    func buildMap(_ url: URL, progress: ((AstcProgress) -> Void)?, isCancelled: () -> Bool) throws -> AstcReport {
        let t0 = Date()
        var report = AstcReport()
        guard let rec = record(url) else { throw AstcError.unreadable(url.lastPathComponent) }
        let base = url.deletingPathExtension().lastPathComponent.lowercased()
        let work = configuration.stateDirectory.appendingPathComponent("work/map-\(base)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        try checkSpace(rec.size / 2)

        var checksum = [UInt8](repeating: 0, count: 64)
        var ignoreList = false
        var mapinfo: Data?
        var minimaps: [String: Data] = [:]
        var converted: [String: URL] = [:]   // archive path to work file
        var prog = AstcProgress(job: url.deletingPathExtension().lastPathComponent)
        try readArchive(url, names: { names in
            prog.total = names.filter { $0.lowercased().hasSuffix(".dds") }.count + 1
        }, visit: { name, bytes in
            if isCancelled() { throw CancellationError() }
            // The engine's ignore filter: names starting with a dot, then springignore.txt.
            if name.hasPrefix(".") { return }
            let low = Self.asciiLower(name)
            let nameHash = SHA512.hash(data: Data(low.utf8))
            for (j, b) in nameHash.enumerated() { checksum[j] ^= b }
            if bytes.count > 0 {
                let h = SHA512.hash(data: bytes)
                for (j, b) in h.enumerated() { checksum[j] ^= b }
            }
            if low == "springignore.txt" { ignoreList = true }
            if low == "mapinfo.lua" { mapinfo = Data(bytes) }
            if low.hasSuffix(".smf"), let mm = Self.smfMinimap(bytes) { minimaps[low] = mm }
            guard low.hasSuffix(".dds") else { return }
            let flip = !low.contains("unitpics")
            let md5 = Insecure.MD5.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
            let file = work.appendingPathComponent(Self.workName(md5, flip: flip))
            if fm.fileExists(atPath: file.path) {
                report.reused += 1
                converted[name] = file
            } else if fm.fileExists(atPath: file.path + ".skip") {
                report.skipped += 1
            } else if try convert(Data(bytes), flip: flip, to: file, what: name) {
                report.converted += 1
                converted[name] = file
            } else {
                report.skipped += 1
                fm.createFile(atPath: file.path + ".skip", contents: nil)
            }
            prog.done += 1
            progress?(prog)
        })
        if isCancelled() { throw CancellationError() }

        var done = rec
        func finishWithout(_ why: String) -> AstcReport {
            lock.lock(); state.maps[url.lastPathComponent] = done; lock.unlock()
            saveState()
            try? fm.removeItem(at: work)
            report.overlayName = why
            report.seconds = Date().timeIntervalSince(t0)
            return report
        }
        guard let mapinfo else { return finishWithout("no overlay: no mapinfo.lua") }
        let info = String(data: mapinfo, encoding: .isoLatin1) ?? ""
        guard let mapName = Self.mapName(info) else { return finishWithout("no overlay: mapinfo.lua has no name") }
        guard let smf = Self.luaString(info, "mapfile"), let minimap = minimaps[Self.asciiLower(smf)] else {
            return finishWithout("no overlay: no SMF minimap")
        }
        let minimapFile = work.appendingPathComponent("minimap.dds")
        if !fm.fileExists(atPath: minimapFile.path) {
            guard try convert(minimap, flip: false, to: minimapFile, what: "minimap") else {
                return finishWithout("no overlay: minimap not converted")
            }
        }
        prog.done = prog.total
        progress?(prog)

        let sum = ignoreList ? "" : checksum.map { String(format: "%02x", $0) }.joined()
        let modinfo = """
        -- Generated by the app's phone texture converter (content/astc/build-maps). Do not edit in the archive.
        -- A texture overlay: loaded only by an engine with ASTC in ArchiveOverlays.
        return {
        \tname = "\(mapName) ASTC",
        \tdescription = "ASTC copies of the DXT textures of the map \(mapName), for iPhones without BC",
        \tmodtype = 0,
        \toverlayChecksum = "\(sum)",
        \tdepend = {},
        }

        """
        var out = converted
        out[Self.minimapName] = minimapFile
        let file = Self.overlayFile(for: url)
        let tmp = configuration.stateDirectory.appendingPathComponent(file + ".tmp")
        let z = try ZipWriter(url: tmp)
        var arcs = Array(out.keys) + ["modinfo.lua"]
        arcs.sort(by: Self.byteLess)
        for arc in arcs {
            if arc == "modinfo.lua" { try z.add(arc, Data(modinfo.utf8)) } else { try z.add(arc, try Data(contentsOf: out[arc]!)) }
        }
        try z.finish()
        try install(tmp, as: games.appendingPathComponent(file))
        done.overlay = file
        report.overlay = games.appendingPathComponent(file)
        report.overlayName = "\(mapName) ASTC"
        _ = finishWithout(report.overlayName)
        report.seconds = Date().timeIntervalSince(t0)
        return report
    }

    // MARK: Pieces

    /// ddsastc on one texture, into `file` atomically. false when it is not 2D DXT.
    func convert(_ dds: Data, flip: Bool, to file: URL, what: String) throws -> Bool {
        var out: UnsafeMutablePointer<UInt8>?
        var size = 0
        let rc = dds.withUnsafeBytes { b in
            ddsastc_convert(b.bindMemory(to: UInt8.self).baseAddress, b.count, flip ? 1 : 0, Self.halve, Self.preset,
                            UInt32(max(1, configuration.threads)), &out, &size)
        }
        if rc == 2 { return false }
        guard rc == 0, let out else { throw AstcError.convertFailed(what) }
        defer { free(out) }
        let tmp = file.appendingPathExtension("tmp")
        try Data(bytesNoCopy: out, count: size, deallocator: .none).write(to: tmp)
        _ = try? fm.removeItem(at: file)
        try fm.moveItem(at: tmp, to: file)
        return true
    }

    /// Puts a finished overlay in place with one rename, replacing any older one.
    func install(_ tmp: URL, as dest: URL) throws {
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) {
            _ = try fm.replaceItemAt(dest, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: dest)
        }
    }

    func checkSpace(_ needed: Int64) throws {
        let want = needed + 300_000_000
        if let free = OfficialConfiguration.volumeFree(configuration.writeDirectory), free < want {
            throw AstcError.noSpace(needed: want)
        }
    }

    static func workName(_ md5: String, flip: Bool) -> String { "\(md5)-h1-medium-\(flip ? "f" : "nf").dds" }

    /// The engine lowers names byte by byte (std::tolower, C locale): ASCII only.
    static func asciiLower(_ s: String) -> String {
        String(decoding: s.utf8.map { (65...90).contains($0) ? $0 + 32 : $0 }, as: UTF8.self)
    }

    /// Python's sort order for the archive names: by bytes.
    static func byteLess(_ a: String, _ b: String) -> Bool { a.utf8.lexicographicallyPrecedes(b.utf8) }

    /// The SMF's minimap as a DXT1 DDS file (1024x1024, 9 levels), as build-maps makes it.
    static func smfMinimap(_ smf: UnsafeRawBufferPointer) -> Data? {
        guard smf.count >= 80, memcmp(smf.baseAddress!, "spring map file\0", 16) == 0 else { return nil }
        let ptr = Int(smf.loadUnaligned(fromByteOffset: 64, as: Int32.self).littleEndian)
        guard ptr > 0, ptr + minimapSize <= smf.count else { return nil }
        var h = Data(count: 128)
        h.withUnsafeMutableBytes { p in
            func w(_ off: Int, _ v: UInt32) { p.storeBytes(of: v.littleEndian, toByteOffset: off, as: UInt32.self) }
            memcpy(p.baseAddress!, "DDS ", 4)
            w(4, 124); w(8, 0x1 | 0x2 | 0x4 | 0x1000 | 0x20000 | 0x80000)
            w(12, 1024); w(16, 1024); w(20, 512 * 1024); w(24, 0); w(28, 9)
            w(76, 32); w(80, 4)
            memcpy(p.baseAddress! + 84, "DXT1", 4)
            w(108, 0x1000 | 0x8 | 0x400000)
        }
        h.append(Data(smf[ptr..<(ptr + minimapSize)]))
        return h
    }

    /// `key = "value"` at the start of a line, the first one, as build-maps reads mapinfo.lua.
    static func luaString(_ text: String, _ key: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "^\\s*" + key + "\\s*=\\s*\"([^\"]*)\"", options: .anchorsMatchLines),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    /// The engine's name for a map: mapinfo's name, plus its version unless the name holds it.
    static func mapName(_ info: String) -> String? {
        guard let name = luaString(info, "name") else { return nil }
        let version = luaString(info, "version") ?? ""
        return version.isEmpty || name.contains(version) ? name : "\(name) \(version)"
    }
}
