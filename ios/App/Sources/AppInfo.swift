import BarLobby
import Foundation
import MachO
import os

enum AppInfo {
    /// BarBuildStamp from the Info.plist: build time, source commit, engine (scripts/build.sh).
    static var buildStamp: String {
        Bundle.main.object(forInfoDictionaryKey: "BarBuildStamp") as? String ?? "unknown"
    }

    /// The LC_UUID of the app's executable, which changes with every link. Compare it
    /// with `dwarfdump --uuid Bar.app/Bar` on the Mac to see which build a run used.
    static func executableUUID() -> String {
        for i in 0..<_dyld_image_count() {
            guard let h = _dyld_get_image_header(i), h.pointee.filetype == UInt32(MH_EXECUTE) else { continue }
            var p = UnsafeRawPointer(h).advanced(by: MemoryLayout<mach_header_64>.size)
            for _ in 0..<h.pointee.ncmds {
                let lc = p.assumingMemoryBound(to: load_command.self).pointee
                if lc.cmd == UInt32(LC_UUID) {
                    let u = p.assumingMemoryBound(to: uuid_command.self).pointee.uuid
                    return UUID(uuid: u).uuidString
                }
                p = p.advanced(by: Int(lc.cmdsize))
            }
        }
        return "unknown"
    }

    /// The memory this process may still allocate before iOS kills it. With the
    /// increased memory limit entitlement this is the raised ceiling.
    static func availableMemoryMB() -> Int { Int(os_proc_available_memory() / 1_048_576) }

    /// What iOS counts against the app's memory limit (phys_footprint), in MB.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }

    /// iOS's thermal state: nominal, fair, serious or critical. From serious on, iOS
    /// lowers CPU and GPU clocks, and in lockstep the slowest phone sets the game's pace.
    static func thermalState() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
}

/// Logs every change of the thermal state, so app.log puts it next to the FPS lines.
enum ThermalWatch {
    private static var observer: NSObjectProtocol?

    static func start() {
        guard observer == nil else { return }
        AppLog.write("thermal \(AppInfo.thermalState())")
        observer = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in
            AppLog.write("thermal now \(AppInfo.thermalState()), memory \(AppInfo.footprintMB()) MB")
        }
    }
}

/// Files the app and engine use, laid out as docs/content.md says:
///   Library/Application Support/bar/          engine write dir (settings, infolog, demos)
///   Library/Application Support/bar/content/  synced game and maps, read only data dir
///   <bundle>/engine/                          engine base content, read only data dir
enum AppPaths {
    static let writeDir: URL = {
        let support = try! FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        let dir = support.appendingPathComponent("bar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        var d = dir
        try? d.setResourceValues(v)
        return dir
    }()
    static var contentDir: URL { writeDir.appendingPathComponent("content", isDirectory: true) }
    static var engineResources: URL { Bundle.main.bundleURL.appendingPathComponent("engine", isDirectory: true) }
    static var startScript: URL { writeDir.appendingPathComponent("script.txt") }
    static var infolog: URL { writeDir.appendingPathComponent("infolog.txt") }
    static var appLog: URL { writeDir.appendingPathComponent("app.log") }
    /// Mesa's shader cache; iOS may clear it, which only costs a slower load.
    static var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mesa", isDirectory: true)
    }
    /// Empties Mesa's shader cache when the executable changed. Zink keys every entry by
    /// the build's LC_UUID, so a new build never reads the old build's entries and they
    /// would only take space. Metal's own cache (Caches/<bundle id>/com.apple.metal) is
    /// keyed by shader source and is left alone: it is the part that saves load time.
    static func prepareShaderCache() -> URL {
        let dir = cacheDir
        let marker = dir.appendingPathComponent("build-uuid")
        let uuid = AppInfo.executableUUID()
        if (try? String(contentsOf: marker, encoding: .utf8)) != uuid {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? uuid.write(to: marker, atomically: true, encoding: .utf8)
        }
        return dir
    }
    /// The manifest BarContent caches after a sync.
    static var cachedManifest: URL { contentDir.appendingPathComponent(".bar-sync/manifest.json") }
}

/// Servers the build was made with (local.conf, through the Info.plist; project.yml).
/// Empty means none: BAR's official lobby, BAR's mirrors, no push.
enum BuildConfig {
    private static func value(_ key: String) -> String? {
        guard let v = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let t = v.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
    /// An own lobby server offered besides BAR's (BAR_LOBBY_HOST).
    static let lobbyHost: String? = value("BarLobbyHost")
    static let lobbyPort: Int? = value("BarLobbyPort").flatMap(Int.init).flatMap { (1...65535).contains($0) ? $0 : nil }
    /// An own content server's manifest (BAR_CONTENT_URL).
    static let contentURL: URL? = value("BarContentURL").flatMap(URL.init(string:))
    /// Where push tokens go (BAR_PUSH_URL); none means push is off.
    static let pushURL: URL? = value("BarPushURL").flatMap(URL.init(string:))
    /// The debug join screen's host (BAR_GAME_HOST).
    static let gameHost: String? = value("BarGameHost")
}

/// Settings screen values, remembered between launches. Launch arguments override
/// them (`-BarName tester`), which is how the simulator test drives the app.
enum Settings {
    static let defaultHost = BuildConfig.gameHost ?? ""
    static let defaultPort = 8452

    private static var d: UserDefaults { .standard }
    static var host: String {
        get { d.string(forKey: "BarHost").flatMap { $0.isEmpty ? nil : $0 } ?? defaultHost }
        set { d.set(newValue, forKey: "BarHost") }
    }
    static var port: Int {
        get { let p = d.integer(forKey: "BarPort"); return (1...65535).contains(p) ? p : defaultPort }
        set { d.set(newValue, forKey: "BarPort") }
    }
    static var playerName: String {
        get { d.string(forKey: "BarName") ?? "" }
        set { d.set(newValue, forKey: "BarName") }
    }
    /// The own content server's manifest, if there is one (`-BarContentURL ""` for none).
    /// Without one the game and maps come from BAR's mirrors (OfficialFiles).
    static var contentURL: URL? {
        guard let v = d.string(forKey: "BarContentURL") else { return BuildConfig.contentURL }
        return v.isEmpty ? nil : URL(string: v)
    }
    /// Test hook: join with the remembered settings as soon as the join screen shows.
    static var autoJoin: Bool { d.bool(forKey: "BarAutoJoin") }
    /// Test hook: with autoJoin, games to play in one launch (`-BarRepeat 2`), each after
    /// the last one's engine has returned (docs/building.md).
    static var repeatGames: Int { max(1, d.integer(forKey: "BarRepeat")) }
    static var repeatDelay: TimeInterval {
        let v = d.double(forKey: "BarRepeatDelay"); return v > 0 ? v : 20
    }
    /// Where this phone's push token goes (Push.swift): the build's push server, which
    /// takes `POST v1/push-token` for the lobby's invites (docs/building.md). None when
    /// the build has no BAR_PUSH_URL; `-BarLobbyURL ""` turns it off.
    /// The Simulator sends no token to the live server, whatever lobby it uses,
    /// unless `-BarLobbyURL` names one or `-BarAllowLiveLobby YES` is given.
    static var lobbyURL: URL? {
        guard let v = d.string(forKey: "BarLobbyURL") else {
            return isSimulator && !allowLiveLobby ? nil : BuildConfig.pushURL
        }
        return v.isEmpty ? nil : URL(string: v)
    }
    /// Push is on: the build names a push server. Without one the app never registers
    /// with APNs (and carries no aps-environment entitlement to do it with).
    static var pushEnabled: Bool { BuildConfig.pushURL != nil }
    /// True when the build names an own lobby server to offer besides BAR's.
    static var ownLobby: Bool { !liveLobbyHost.isEmpty }
    /// Which lobby the app signs in to (docs/lobby.md): BAR's official
    /// one with a BAR account, or the build's own lobby. With an own lobby it is picked on
    /// the first launch and changed in Settings; `-BarLobbyServer official|own` for
    /// test runs. Without one, BAR's, unless a test names its lobby with `-BarLobbyHost`.
    static var lobbyServer: LobbyServerMode {
        get {
            let testLobby = !(d.string(forKey: "BarLobbyHost") ?? "").isEmpty
            let picked = d.string(forKey: "BarLobbyServer").flatMap(LobbyServerMode.init(stored:))
            guard ownLobby || (testLobby && picked == .own) else { return .official }
            return picked ?? .own
        }
        set { d.set(newValue.rawValue, forKey: "BarLobbyServer") }
    }
    /// False until the first launch's server choice (or a launch argument) named one.
    /// With only BAR's lobby there is nothing to choose.
    static var serverChosen: Bool { !ownLobby || d.string(forKey: "BarLobbyServer") != nil }
    /// The own lobby server (Spring protocol, docs/lobby.md), empty for none.
    static let liveLobbyHost = BuildConfig.lobbyHost ?? ""
    /// BAR's own lobby (Teiserver), as `SpringLobby.Options.bar` names it.
    static let barLobbyHost = SpringLobby.Options.bar(userID: "").host
    static let barLobbyPort = SpringLobby.Options.bar(userID: "").port
    /// `-BarLobbyHost` points either server at a test lobby.
    static var lobbyHost: String {
        d.string(forKey: "BarLobbyHost").flatMap { $0.isEmpty ? nil : $0 }
            ?? (lobbyServer == .official ? barLobbyHost : liveLobbyHost)
    }
    /// Opt-in for a Simulator build to use the live lobby (`-BarAllowLiveLobby YES`).
    static var allowLiveLobby: Bool { d.bool(forKey: "BarAllowLiveLobby") }
    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }
    /// True in the Simulator when the lobby host is the live one (ours, or BAR's) and
    /// there is no opt-in. A test client that lost its launch arguments would otherwise
    /// register test names on the Mac owner's login in the live database, or sign in to
    /// BAR's real server. Device builds never refuse.
    static var liveLobbyRefused: Bool {
        guard isSimulator, !allowLiveLobby else { return false }
        return lobbyServer == .official ? isBarLobby(lobbyHost) : isLiveLobby(lobbyHost)
    }

    /// BAR's real lobby by name (any beyondallreason.info host) or, with `resolve`, by
    /// address (a blocking lookup, so the device skips it).
    static func isBarLobby(_ host: String, resolve: Bool = true) -> Bool {
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        if h == "beyondallreason.info" || h.hasSuffix(".beyondallreason.info") { return true }
        guard resolve else { return false }
        return !addresses(barLobbyHost).isDisjoint(with: addresses(h))
    }

    /// The live lobby by name (full or its first label) or, with `resolve`, by any
    /// address it resolves to (a blocking lookup, so the device skips it).
    static func isLiveLobby(_ host: String, resolve: Bool = true) -> Bool {
        guard ownLobby else { return false }
        var h = host.lowercased()
        if h.hasSuffix(".") { h.removeLast() }
        let live = liveLobbyHost.lowercased()
        if h == live || h == live.split(separator: ".").first.map(String.init) { return true }
        guard resolve else { return false }
        return !addresses(liveLobbyHost).isDisjoint(with: addresses(h))
    }

    private static func addresses(_ host: String) -> Set<String> {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return [] }
        defer { freeaddrinfo(first) }
        var out = Set<String>()
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let a = p {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                out.insert(String(cString: buf))
            }
            p = a.pointee.ai_next
        }
        return out
    }
    /// BAR's content mirrors for a test run: `-BarTestMirror http://127.0.0.1:<port>` serves
    /// `byar/` (rapid) and `find` (maps) from a fake mirror. Simulator only; a phone always
    /// uses BAR's.
    static var testMirror: URL? {
        guard isSimulator, let v = d.string(forKey: "BarTestMirror"), !v.isEmpty else { return nil }
        return URL(string: v)
    }
    /// Where a runtime-art build fetches BAR's lobby art from in a test run:
    /// `-BarArtSource https://host` takes the scheme, host and port of every source in the
    /// art manifest (RuntimeArt). Simulator only.
    static var testArtSource: URL? {
        guard isSimulator, let v = d.string(forKey: "BarArtSource"), !v.isEmpty else { return nil }
        return URL(string: v)
    }
    /// True in the Simulator with no test mirror and no opt-in: a room's game and map are
    /// never fetched from BAR's real mirrors by a test run that lost its launch arguments.
    static var barMirrorRefused: Bool { isSimulator && testMirror == nil && !allowLiveLobby }
    static var lobbyPort: Int {
        let p = d.integer(forKey: "BarLobbyPort")
        if (1...65535).contains(p) { return p }
        return lobbyServer == .official ? barLobbyPort : BuildConfig.lobbyPort ?? 8200
    }
    /// How touch reaches a game in BAR's rooms (TouchWidgets.swift): the Touch overlay
    /// until the user widget path is tried on a phone, then user widgets. Settings,
    /// or `-BarRoomTouch overlay|userWidgets` for test runs.
    static var barRoomTouch: TouchPath {
        get { d.string(forKey: "BarRoomTouch").flatMap(TouchPath.init(rawValue:)) ?? .overlay }
        set { d.set(newValue.rawValue, forKey: "BarRoomTouch") }
    }
    /// Debug switch: the in-memory lobby with made-up players instead of the real one
    /// (`-BarLocalLobby YES`).
    static var useLocalLobby: Bool { d.bool(forKey: "BarLocalLobby") }
}

/// A small log of the app's own events, next to the engine's infolog.txt.
/// Logs the memory footprint each time it passes a new 128 MB step, sampled
/// five times a second, so app.log shows how close the app came before iOS
/// ended it (a jetsam kill leaves no other trace in the app's own files).
enum MemoryWatch {
    private static var timer: DispatchSourceTimer?
    private static var peak = 0

    static func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "bar.memwatch"))
        t.schedule(deadline: .now(), repeating: .milliseconds(200))
        t.setEventHandler {
            let mb = AppInfo.footprintMB()
            if mb / 128 > peak / 128 {
                AppLog.write("memory peak \(mb) MB, available \(AppInfo.availableMemoryMB()) MB")
            }
            peak = max(peak, mb)
        }
        t.resume()
        timer = t
    }
}

enum AppLog {
    private static let queue = DispatchQueue(label: "bar.applog")
    private static let fmt: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func write(_ line: String) {
        let text = "\(fmt.string(from: Date())) \(line)\n"
        NSLog("bar: %@", line)
        queue.async {
            let url = AppPaths.appLog
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile()
                h.write(Data(text.utf8))
                try? h.close()
            } else {
                try? Data(text.utf8).write(to: url)
            }
        }
    }
}
