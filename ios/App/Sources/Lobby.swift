import BarContent
import BarLobby
import Foundation

/// What the lobby screens share: the game data from the content server and the lobby
/// service: BAR's official lobby or the build's own (SpringLobby, by
/// `Settings.lobbyServer`), or with `-BarLocalLobby YES` the in-memory one with made-up
/// players (docs/lobby-client.md).
enum Lobby {
    /// https://<content host>/lobby/, next to the manifest. With no content server, a
    /// name that never resolves (RFC 6761): the cache, or nothing.
    static let gameData = GameDataClient(
        base: (Settings.contentURL ?? URL(string: "https://no-content-server.invalid/manifest.json")!)
            .deletingLastPathComponent().appendingPathComponent("lobby", isDirectory: true),
        cacheDir: AppPaths.writeDir.appendingPathComponent("lobby-cache", isDirectory: true))

    /// A new service for the chosen server; LobbyApp makes another when Settings changes it.
    static func makeService() -> LobbyService {
        let official = Settings.lobbyServer == .official
        // Autojoin test launches (live-test.sh, device-test.sh, perf-run.sh) join a game
        // host directly and need no lobby: they never sign in to the live one unless
        // asked with -BarAllowLiveLobby YES, on the Simulator and on phones alike.
        let autoJoinLocal = Settings.autoJoin && !Settings.allowLiveLobby
            && (official || Settings.isLiveLobby(Settings.lobbyHost, resolve: Settings.isSimulator))
        if autoJoinLocal {
            AppLog.write("LOBBY: autojoin test launch, the in-memory lobby instead of the live \(Settings.lobbyHost) (-BarAllowLiveLobby YES to sign in there)")
        }
        if Settings.useLocalLobby || autoJoinLocal {
            if Settings.useLocalLobby { AppLog.write("LOBBY: the in-memory lobby (-BarLocalLobby YES)") }
            var o = LocalLobby.Options()
            o.launchHost = Settings.host
            o.launchPort = Settings.port
            return LocalLobby(options: o)
        }
        var o = official ? SpringLobby.Options.bar(userID: BarAccount.userID) : SpringLobby.Options()
        o.host = Settings.lobbyHost
        o.port = Settings.lobbyPort
        if Settings.liveLobbyRefused {
            // A name that never resolves (RFC 6761), so the app shows the lobby as
            // unreachable and nothing is sent.
            o.host = "live-lobby-refused.invalid"
            AppLog.write("LOBBY REFUSED: \(Settings.lobbyHost):\(Settings.lobbyPort) is the LIVE \(official ? "BAR" : "own") lobby and this is a Simulator build. Pass -BarLobbyHost and -BarLobbyPort for a test lobby, or -BarAllowLiveLobby YES to use the live one on purpose")
        } else if official {
            AppLog.write("LOBBY: BAR \(o.host):\(o.port) (\(Settings.isBarLobby(o.host, resolve: Settings.isSimulator) ? "BAR's real lobby" : "not BAR's lobby")\(Settings.isSimulator ? ", Simulator" : ""))")
        } else {
            let live = Settings.isLiveLobby(o.host, resolve: Settings.isSimulator)
            AppLog.write("LOBBY: \(o.host):\(o.port) (\(live ? "LIVE lobby" : "not the live lobby")\(Settings.isSimulator ? ", Simulator" : ""))")
        }
        o.agent = "BAR-iOS \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")"
        // The sync bit: unsynced while the room's map is not on the phone, and in BAR's
        // rooms also its exact game (OfficialFiles).
        if official {
            o.hasContent = { map, game in OfficialFiles.shared.has(map: map, game: game) }
        } else {
            o.hasContent = { map, _ in MapFiles.shared.has(mapNamed: map) }
        }
        return SpringLobby(options: o)
    }

    /// The lobby data, and the map archives it names for MapFiles.
    static func loadGameData() async -> GameData? {
        guard let d = try? await gameData.load() else { return nil }
        MapFiles.shared.learn(d)
        return d
    }
}

/// Whether a map's archive is in the content dir, and fetching just that one archive
/// before Ready (lobby-ui.md, Map download). The launch sync fetches every map the host
/// has, so this matters when the host gained a map since, or the sync was skipped.
final class MapFiles: @unchecked Sendable {
    static let shared = MapFiles()
    private let lock = NSLock()
    private var archives: [String: String] = [:]

    func learn(_ d: GameData) {
        lock.lock(); defer { lock.unlock() }
        for m in d.maps.maps { archives[m.name] = m.archive }
    }

    /// A map the lobby data does not name counts as present: nothing to fetch it by.
    func has(mapNamed name: String) -> Bool {
        lock.lock()
        let archive = archives[name]
        lock.unlock()
        return archive.map(has(archive:)) ?? true
    }

    /// Only a map the lobby data names and the content dir holds; BAR's rooms use maps
    /// our server has never heard of.
    func hasKnown(mapNamed name: String) -> Bool {
        lock.lock()
        let archive = archives[name]
        lock.unlock()
        return archive.map(has(archive:)) ?? false
    }

    func has(_ m: GameMap) -> Bool { has(archive: m.archive) }

    /// The content dir's archive of a map the lobby data names, when it is there.
    func url(mapNamed name: String) -> URL? {
        lock.lock()
        let archive = archives[name]
        lock.unlock()
        guard let archive, has(archive: archive) else { return nil }
        return AppPaths.contentDir.appendingPathComponent(Self.path(archive))
    }

    private func has(archive: String) -> Bool {
        FileManager.default.fileExists(atPath: AppPaths.contentDir.appendingPathComponent(Self.path(archive)).path)
    }

    /// maps.json's `archive` is the manifest path ("maps/x.sdz"); older data had the bare name.
    static func path(_ archive: String) -> String { archive.hasPrefix("maps/") ? archive : "maps/\(archive)" }

    /// Downloads the map's archive from the content server; progress is 0 to 1.
    func download(_ m: GameMap, progress: @escaping @Sendable (Double) -> Void) async throws {
        AppLog.write("map download: \(m.archive) is not on the phone, fetching it")
        guard let url = Settings.contentURL else { throw LobbyError.refused("No content server to fetch \(m.name) from") }
        let cfg = SyncConfiguration(manifestURL: url, contentDirectory: AppPaths.contentDir)
        let r: (downloaded: Int, missing: [String])
        do {
            r = try await ContentSync(configuration: cfg).fetch(paths: [Self.path(m.archive)]) { p in
                if p.bytesTotal > 0 { progress(Double(p.bytesDone) / Double(p.bytesTotal)) }
            }
        } catch {
            AppLog.write("map download: \(m.archive) failed: \(error)")
            throw error
        }
        if !r.missing.isEmpty { throw LobbyError.refused("The content server does not have \(m.name)") }
        AppLog.write("map download: \(m.archive), \(r.downloaded) file")
    }
}

extension EngineLaunch {
    /// The started battle, as the engine joins it, with the lobby's script password, and
    /// whether the room is BAR's (the touch path).
    init(_ g: GameLaunch) {
        self.init(host: g.host, port: g.port, playerName: g.playerName, scriptPassword: g.scriptPassword)
        barRoom = Settings.lobbyServer == .official
    }
}
