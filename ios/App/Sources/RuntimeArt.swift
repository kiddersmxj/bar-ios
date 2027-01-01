// SPDX-License-Identifier: GPL-2.0-or-later
import BarContent
import Foundation

/// BAR's lobby art for a build that carries none (BAR_ART_AT_RUNTIME, docs/lobby.md): the
/// build's art manifest, `Bar.app/Lobby/art-manifest.tsv`, names each file, and the launch
/// flow fetches them once into Application Support/lobby-art (LobbyArt in BarContent).
/// A build with the art in the bundle has no manifest, and none of this runs.
enum RuntimeArt {
    static let manifestURL = BarArt.root.appendingPathComponent("art-manifest.tsv")
    static let enabled = FileManager.default.fileExists(atPath: manifestURL.path)

    static let root: URL = {
        let support = try! FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true)
        let dir = support.appendingPathComponent("lobby-art", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Fetched again when needed: not in the phone's backup.
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        var d = dir
        try? d.setResourceValues(v)
        return dir
    }()

    /// The store for the build's manifest; nil without one, or when it cannot be read.
    static func store() -> LobbyArt.Store? {
        guard enabled, let text = try? String(contentsOf: manifestURL, encoding: .utf8) else { return nil }
        do {
            let s = LobbyArt.Store(manifest: try LobbyArt.parse(text), root: root)
            s.source = Settings.testArtSource
            return s
        } catch {
            AppLog.write("lobby art: the build's art manifest: \(error)")
            return nil
        }
    }

    /// True until the art is fetched. At launch, points BarArt at the art when it is in.
    static let needed: Bool = {
        guard enabled else { return false }
        if let s = store(), s.isComplete {
            BarArt.useFetched(s.directory)
            AppLog.write("lobby art: the fetched copy, \(s.manifest.items.count) files")
            return false
        }
        return true
    }()

    /// Why the Simulator will not fetch: BAR's real sources, with no test source and no opt-in.
    static var refused: Bool { Settings.isSimulator && Settings.testArtSource == nil && !Settings.allowLiveLobby }
}
