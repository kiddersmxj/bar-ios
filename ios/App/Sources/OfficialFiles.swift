import BarContent
import BarLobby
import Foundation

/// The exact game and map a BAR room uses, fetched from BAR's own mirrors into the
/// engine's write dir (docs/content.md, Official rooms). Not the content dir: its syncer
/// deletes what our server's manifest does not list. Pool files our server's content already
/// has are hard linked, so a phone with our server's game fetches only what changed.
final class OfficialFiles: @unchecked Sendable {
    static let shared = OfficialFiles()
    let content: OfficialContent = {
        var c = OfficialConfiguration(dataDirectory: AppPaths.writeDir, otherDataDirectories: [AppPaths.contentDir])
        if let m = Settings.testMirror {
            // A fake mirror on the Mac's loopback (Simulator test runs only).
            c.rapidRepo = m.appendingPathComponent("byar")
            c.mapSearch = m.appendingPathComponent("find")
            c.mirrorSchemes = ["https", "http"]
            AppLog.write("official content: test mirror \(m.absoluteString)")
        } else if Settings.barMirrorRefused {
            // A name that never resolves (RFC 6761): the room shows the fetch as offline.
            c.rapidRepo = URL(string: "https://bar-mirror-refused.invalid/byar")!
            c.mapSearch = URL(string: "https://bar-mirror-refused.invalid/find")!
            AppLog.write("official content: Simulator without -BarTestMirror, BAR's real mirrors refused (-BarAllowLiveLobby YES to use them)")
        }
        return OfficialContent(configuration: c)
    }()

    /// The sync bit for a BAR room: both on the phone, as Chobby decides it.
    func has(map: String, game: String) -> Bool {
        content.has(game: game) && (content.has(map: map) || MapFiles.shared.hasKnown(mapNamed: map))
    }

    /// Which of the two the phone lacks, for the room screen's offer.
    func missing(map: String, game: String) -> (game: Bool, map: Bool) {
        (!content.has(game: game), !(content.has(map: map) || MapFiles.shared.hasKnown(mapNamed: map)))
    }

    /// Fetches whatever of the room's game and map is missing. Cancel by cancelling the task.
    func download(map: String, game: String, progress: @escaping @Sendable (OfficialProgress) -> Void) async throws {
        AppLog.write("official content: fetching \(game) and \(map) from BAR's mirrors")
        do {
            // A map our server's content holds is not fetched again; the game is looked up
            // in both data dirs by ensure itself.
            let r = try await content.ensure(game: game, map: MapFiles.shared.hasKnown(mapNamed: map) ? nil : map,
                                             progress: progress)
            AppLog.write(String(format: "official content: done in %.0f s, game %@ (%d present, %d linked, %d fetched, %lld bytes), map %@ (%lld bytes)",
                                r.seconds, r.gameHash ?? "already there", r.poolPresent, r.poolLinked, r.poolFetched,
                                r.poolBytes, r.mapFile ?? "already there", r.mapBytes))
            // The new game's or map's textures, converted for a phone without BC.
            Task { @MainActor in PhoneTextures.shared.kick() }
        } catch {
            AppLog.write("official content: \(game) / \(map) failed: \(error)")
            throw error
        }
    }

    // MARK: Offline skirmish with no content server (docs/offline.md)

    /// Maps offered offline when there is no content server: a few of BAR's, fetched from
    /// its mirrors on first use (config/phone/starter-maps.json, the lobby data of each).
    static let starterMaps: [GameMap] = {
        guard let url = Bundle.main.url(forResource: "starter-maps", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode(MapList.self, from: data) else { return [] }
        return list.maps
    }()

    /// The game offline skirmish plays with no content server: BAR's build fetched last.
    static var offlineGame: String? {
        get { UserDefaults.standard.string(forKey: "BarOfflineGame") }
        set { UserDefaults.standard.set(newValue, forKey: "BarOfflineGame") }
    }

    /// The offline game is on the phone.
    var hasOfflineGame: Bool { Self.offlineGame.map { content.has(game: $0) } ?? false }

    /// What offline skirmish needs before it starts: the game (BAR's current build, once)
    /// and the map. Returns the game to play.
    func ensureOffline(map: String, progress: @escaping @Sendable (OfficialProgress) -> Void) async throws -> String {
        var game = Self.offlineGame
        if game == nil || !content.has(game: game!) {
            game = try await content.currentGame()
        }
        let g = game!
        AppLog.write("offline content: \(g) and \(map) from BAR's mirrors")
        do {
            let r = try await content.ensure(game: g, map: content.has(map: map) ? nil : map, progress: progress)
            AppLog.write(String(format: "offline content: done in %.0f s, game %@ (%d fetched, %lld bytes), map %@ (%lld bytes)",
                                r.seconds, r.gameHash ?? "already there", r.poolFetched, r.poolBytes,
                                r.mapFile ?? "already there", r.mapBytes))
        } catch {
            AppLog.write("offline content: \(g) / \(map) failed: \(error)")
            throw error
        }
        Self.offlineGame = g
        // The game's and map's textures, converted for a phone without BC.
        Task { @MainActor in PhoneTextures.shared.start() }
        return g
    }

    /// A failed download in plain words for the room screen.
    static func plainWords(_ error: Error) -> String {
        switch error {
        case let e as OfficialError:
            switch e {
            case .noSpace: return e.description
            case .gameNotFound: return "BAR's mirror does not have this room's game"
            case .mapNotFound: return "BAR's mirror does not have this room's map"
            case .badMapEntry, .mapMismatch: return "The map from BAR's mirror was damaged. Try again"
            case .filesFailed(let f): return "\(f.count) game files did not download. Check the connection and try again"
            case .http(_, let status) where status == 404: return "Not found on BAR's mirror"
            case .http(_, let status): return "BAR's mirror answered with an error (\(status)). Try again later"
            }
        case let e as URLError:
            switch e.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return "No internet connection. Connect and try again"
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut, .secureConnectionFailed:
                return "Cannot reach BAR's mirror. Try again later"
            default: return "The download stopped (\(e.code.rawValue)). Try again"
            }
        case DownloadError.httpStatus(_, 404): return "Not found on BAR's mirror"
        case DownloadError.httpStatus(_, let status): return "BAR's mirror answered with an error (\(status)). Try again later"
        case is DownloadError: return "A file from BAR's mirror was damaged. Try again"
        default: return "The download failed. Try again"
        }
    }
}
