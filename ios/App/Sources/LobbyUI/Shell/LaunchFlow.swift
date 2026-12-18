import BarContent
import BarLobby
import Foundation
import Observation
import UIKit

/// The launch steps under BAR's loading art (mockup 1): Tailscale, the lobby server, the
/// game content. Replaces the old content screen; the sync itself is BarContent's, as
/// before (docs/ios-app.md, docs/content.md). docs/lobby-ui.md, Launch.
@MainActor @Observable
final class LaunchFlow {
    enum State: Equatable { case waiting, working, done, failed }

    struct Step: Equatable {
        var title: String
        var detail: String = ""
        var state: State = .waiting
    }

    var tailscale = Step(title: "Tailscale")
    var server = Step(title: "Server")
    var content = Step(title: "Game content")

    /// While downloading: the block with the bar.
    var downloading = false
    var fraction: Double = 0
    var heading = "Checking game content"
    var leftLine = ""
    var rightLine = ""

    /// Set when a step failed: the line to show and what can be done.
    var failure: String?
    var offerTailscale = false
    /// The lobby refused the name: offer the name prompt again.
    var offerChangeName = false
    /// The login already has this name (the lobby said so): offer to sign in as it.
    var suggestedName: String?
    /// Another device signed in with our name (newest sign-in wins). Nothing retries by
    /// itself until the player taps Sign in here, or the two devices would fight.
    var elsewhere: String?
    /// First launch: the name prompt shows in the panel before signing in.
    var askName = false
    var name = Settings.playerName
    var nameError: String?

    let tip: String = LaunchFlow.randomTip()

    private var task: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var spaceChecked = false
    private var startedAt = Date()
    private var running = false

    static let nameKey = "BarNameConfirmed"

    func start() {
        guard !running, elsewhere == nil else { return }
        running = true
        failure = nil
        offerTailscale = false
        task?.cancel()
        task = Task { await run() }
    }

    func retry() {
        running = false
        for s in [\LaunchFlow.tailscale, \LaunchFlow.server, \LaunchFlow.content] where self[keyPath: s].state == .failed {
            self[keyPath: s].state = .waiting
        }
        start()
    }

    /// From the offline home: every step again, the content sync included.
    func retryOnline() {
        task?.cancel()
        running = false
        failure = nil
        for s in [\LaunchFlow.tailscale, \LaunchFlow.server, \LaunchFlow.content] {
            self[keyPath: s].state = .waiting
            self[keyPath: s].detail = ""
        }
        start()
    }

    /// The lobby dropped us: the name was signed in on another device.
    func signedInElsewhere(_ device: String) {
        task?.cancel()
        running = false
        elsewhere = device
        askName = false
        server.state = .failed
        server.detail = "Signed in on \(device)"
        failure = "Your name \(Settings.playerName) is signed in on \(device)."
        offerTailscale = false
        offerChangeName = true
        suggestedName = nil
        AppLog.write("launch: signed in on \(device)")
    }

    /// Sign in here: take the name back from the other device.
    func signInHere() {
        elsewhere = nil
        retry()
    }

    /// Back to the name prompt after a refusal.
    func changeName() {
        task?.cancel()
        running = false
        elsewhere = nil
        failure = nil
        offerChangeName = false
        suggestedName = nil
        server.state = .waiting
        server.detail = ""
        name = Settings.playerName
        nameError = nil
        askName = true
    }

    /// The lobby said this login already has a name: use it.
    func signIn(as n: String) {
        Settings.playerName = n
        name = n
        suggestedName = nil
        retry()
    }

    /// The name prompt's Continue.
    func confirmName() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard LocalLobby.validName(n) else {
            nameError = LocalLobby.nameRule
            return
        }
        Settings.playerName = n
        UserDefaults.standard.set(true, forKey: LaunchFlow.nameKey)
        nameError = nil
        askName = false
        running = false
        start()
    }

    private func run() async {
        let app = LobbyApp.shared
        // 1. Tailscale: the server answers only over the tailnet.
        if tailscale.state != .done {
            tailscale.state = .working
            tailscale.detail = "Reaching \(Settings.contentURL.host ?? "the server")"
            if let why = await LaunchFlow.probe(Settings.contentURL) {
                tailscale.state = .failed
                tailscale.detail = "Not reachable"
                // The whole game is on the phone: play offline (docs/offline.md).
                if OfflinePlay.contentReady {
                    tailscale.detail = "Offline"
                    content.state = .done
                    content.detail = GameInfo.load().summary
                    running = false
                    AppLog.write("launch: can't reach \(Settings.contentURL.host ?? "the server") (\(why)), the game is on the phone: offline")
                    LobbyApp.shared.enterOffline()
                    return
                }
                fail("Can't reach \(Settings.contentURL.host ?? "the server"): \(why). Is Tailscale on? "
                     + "The first start needs the network to download the game; after that it plays offline too.", tailscale: true)
                return
            }
            tailscale.state = .done
            tailscale.detail = "On the tailnet"
        }
        // First launch: the name PC players will see.
        if !UserDefaults.standard.bool(forKey: LaunchFlow.nameKey) && !Settings.autoJoin {
            askName = true
            running = false
            return
        }
        // 2. Server: sign in. On our server the lobby knows us by our Tailscale login.
        var me = app.me
        if server.state != .done {
            server.state = .working
            server.detail = Settings.contentURL.host ?? ""
            // The social model listens from before sign-in, so it sees the first friends list.
            app.social.start()
            do {
                let name = Settings.playerName.isEmpty ? "player" : Settings.playerName
                me = try await app.service.signIn(name: name, password: "")
                server.state = .done
                if let u = me {
                    app.me = u
                    if let login = u.login {
                        tailscale.detail = login + (u.device.map { " on \($0)" } ?? "")
                    }
                }
            } catch {
                server.state = .failed
                let said = (error as? LobbyError)?.description ?? error.localizedDescription
                fail("The lobby said: \(said)", tailscale: false)
                // A refused name will not work by retrying: offer another one.
                if error is LobbyError {
                    offerChangeName = true
                    suggestedName = LaunchFlow.existingName(in: said)
                }
                return
            }
        }
        // 3. Game content. Test hook: -BarSkipContent YES (lobby screenshots without 2 GB).
        if UserDefaults.standard.bool(forKey: "BarSkipContent") {
            content.state = .done
            content.detail = "Skipped (test)"
        }
        if content.state != .done {
            guard await sync() else { return }
        }
        running = false
        if UserDefaults.standard.bool(forKey: "BarLaunchHold") { return }
        if Settings.autoJoin {
            // Test runs (live-test.sh, device-test.sh) join straight from the old join screen.
            app.host?.showDebugJoin()
            return
        }
        if let me { app.enterLobby(me: me) }
    }

    /// "Your Tailscale login already has the name 'x'. ..." gives x.
    nonisolated static func existingName(in refusal: String) -> String? {
        guard let r = refusal.range(of: "already has the name '") else { return nil }
        let rest = refusal[r.upperBound...]
        guard let end = rest.firstIndex(of: "'") else { return nil }
        let n = String(rest[..<end])
        return LocalLobby.validName(n) ? n : nil
    }

    private func fail(_ text: String, tailscale: Bool) {
        failure = text
        offerTailscale = tailscale
        offerChangeName = false
        suggestedName = nil
        running = false
        AppLog.write("launch: \(text)")
    }

    // MARK: Content

    private func sync() async -> Bool {
        content.state = .working
        content.detail = "Checking"
        spaceChecked = false
        startedAt = Date()
        beginBackgroundTask()
        defer { endBackgroundTask() }
        let cfg = SyncConfiguration(manifestURL: Settings.contentURL, contentDirectory: AppPaths.contentDir)
        let syncer = ContentSync(configuration: cfg)
        do {
            let report = try await syncer.sync { p in
                Task { @MainActor [weak self] in self?.show(p) }
            }
            AppLog.write("content \(report.upToDate ? "up to date" : "synced"): manifest \(report.manifestID.prefix(12)), "
                + "\(report.downloadedFiles) files \(report.downloadedBytes) bytes downloaded, \(report.deletedFiles) deleted, "
                + String(format: "%.1f s", report.seconds) + (report.manifestFromCache ? ", cached manifest" : ""))
            downloading = false
            content.state = .done
            content.detail = GameInfo.load().summary
            // The lobby data and minimaps, kept for the skirmish screen offline.
            Task { await OfflinePlay.warmCache() }
            return true
        } catch is CancellationError {
            return false
        } catch {
            if failure != nil { return false }   // already stopped for space
            content.state = .failed
            if LaunchFlow.isOutOfSpace(error) {
                noSpace(need: LaunchFlow.spareBytes, free: LaunchFlow.freeBytes())
            } else {
                AppLog.write("content sync failed: \(error)")
                fail("Could not get the game content: \(error.localizedDescription). Downloaded files are kept; Retry carries on.",
                     tailscale: false)
            }
            return false
        }
    }

    private func show(_ p: SyncProgress) {
        guard failure == nil else { return }
        if p.phase == .downloading, p.bytesTotal > 0, !spaceChecked {
            spaceChecked = true
            let need = p.bytesTotal - p.bytesDone + LaunchFlow.spareBytes
            if let free = LaunchFlow.freeBytes(), free < need {
                task?.cancel()
                content.state = .failed
                noSpace(need: need, free: free)
                return
            }
        }
        switch p.phase {
        case .manifest: content.detail = "Fetching the file list"
        case .checking, .verifying: content.detail = "Checking files"
        case .downloading: content.detail = "Downloading"
        case .deleting: content.detail = "Removing old files"
        case .done: content.detail = "Up to date"
        }
        guard p.phase == .downloading, p.bytesTotal > 0 else { return }
        downloading = true
        heading = "Downloading game content"
        fraction = Double(p.bytesDone) / Double(p.bytesTotal)
        leftLine = String(format: "%@ of %@", LaunchFlow.size(p.bytesDone), LaunchFlow.size(p.bytesTotal))
        var right = "\(LaunchFlow.group(p.filesDone)) of \(LaunchFlow.group(p.filesTotal)) files"
        let t = Date().timeIntervalSince(startedAt)
        if fraction > 0.02, t > 5 {
            let left = t / fraction - t
            right += left < 90 ? ", under 2 min left" : ", \(Int(left / 60)) min left"
        }
        if p.filesFailed > 0 { right += ", \(p.filesFailed) failed" }
        rightLine = right
    }

    /// Room kept free beyond the download: the engine's cache, shaders and logs.
    nonisolated static let spareBytes: Int64 = 300_000_000

    nonisolated static func freeBytes() -> Int64? {
        let v = try? AppPaths.writeDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage
    }

    private func noSpace(need: Int64, free: Int64?) {
        let freeText = free.map { String(format: "%.1f GB", Double($0) / 1e9) } ?? "too little"
        AppLog.write("content sync stopped: not enough space, need \(need) bytes, free \(free ?? -1)")
        fail(String(format: "Not enough space: the game needs %.1f GB more and %@ is free. ", Double(need) / 1e9, freeText)
             + "Free some space (Settings, General, iPhone Storage), then Retry.", tailscale: false)
    }

    nonisolated private static func isOutOfSpace(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError)
            || (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC))
            || (e.userInfo[NSUnderlyingErrorKey] as? Error).map(isOutOfSpace) ?? false
    }

    private func beginBackgroundTask() {
        // A quick app switch should not cost the sync; iOS gives about 30 s.
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "content sync") { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }

    // MARK: Helpers

    /// nil when the content host answers over HTTP; otherwise why not.
    static func probe(_ url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        do {
            _ = try await URLSession.shared.data(for: req)
            return nil
        } catch let e as URLError {
            switch e.code {
            case .notConnectedToInternet: return "no network"
            case .timedOut: return "no answer"
            case .cannotFindHost, .dnsLookupFailed: return "name not found"
            case .cannotConnectToHost: return "connection refused"
            default: return e.localizedDescription
            }
        } catch {
            return error.localizedDescription
        }
    }

    /// "1.32 GB", "640 MB".
    nonisolated static func size(_ b: Int64) -> String {
        b >= 1_000_000_000 ? String(format: "%.2f GB", Double(b) / 1e9) : String(format: "%.0f MB", Double(b) / 1e6)
    }

    /// 3112 as "3 112", as the mockup writes it.
    nonisolated static func group(_ n: Int) -> String {
        let s = String(n)
        guard s.count > 3 else { return s }
        var out = ""
        for (i, c) in s.enumerated() {
            if i > 0, (s.count - i) % 3 == 0 { out.append(" ") }
            out.append(c)
        }
        return out
    }

    static func randomTip() -> String {
        guard let data = try? Data(contentsOf: BarArt.root.appendingPathComponent("text/tips.json")),
              let tips = try? JSONDecoder().decode([String: String].self, from: data),
              let t = tips.values.randomElement() else { return "" }
        return t.replacingOccurrences(of: "\n", with: " ")
    }
}

/// Game and map names from the manifest BarContent cached, for display.
struct GameInfo {
    var game = "?"
    var map = "?"
    var engine = "?"
    var maps = 0

    /// "BAR test-32096, 6 maps".
    var summary: String {
        let g = game.replacingOccurrences(of: "Beyond All Reason ", with: "BAR ")
        return maps > 0 ? "\(g), \(maps) maps" : g
    }

    static func load() -> GameInfo {
        struct F: Decodable { var path: String? }
        struct M: Decodable { var game: String?; var map: String?; var engine: String?; var files: [F]? }
        guard let data = try? Data(contentsOf: AppPaths.cachedManifest),
              let m = try? JSONDecoder().decode(M.self, from: data) else { return GameInfo() }
        let maps = m.files?.filter { ($0.path ?? "").hasPrefix("maps/") && !($0.path ?? "").hasSuffix(".gz") }.count ?? 0
        return GameInfo(game: m.game ?? "?", map: m.map ?? "?", engine: m.engine ?? "?", maps: maps)
    }
}
