import BarContent
import Foundation

/// The exact game and map a BAR room uses, fetched from BAR's own mirrors into the
/// engine's write dir (docs/content.md, Official rooms). Not the content dir: its syncer
/// deletes what our server's manifest does not list. Pool files our server's content already
/// has are hard linked, so a phone with our server's game fetches only what changed.
final class OfficialFiles: @unchecked Sendable {
    static let shared = OfficialFiles()
    let content = OfficialContent(configuration: OfficialConfiguration(
        dataDirectory: AppPaths.writeDir, otherDataDirectories: [AppPaths.contentDir]))

    /// The sync bit for a BAR room: both on the phone, as Chobby decides it.
    func has(map: String, game: String) -> Bool {
        content.has(game: game) && (content.has(map: map) || MapFiles.shared.hasKnown(mapNamed: map))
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
        } catch {
            AppLog.write("official content: \(game) / \(map) failed: \(error)")
            throw error
        }
    }
}
