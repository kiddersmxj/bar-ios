import BarContent
import Foundation

/// How the phone's touch controls reach a game (docs/mobile-game.md, Touch in BAR rooms).
enum TouchPath: String {
    /// The Touch overlay: our widgets load as game widgets (Recoil astc-overlay,
    /// `ArchiveOverlays = ASTC Touch`). The own server game always, BAR rooms by default.
    case overlay
    /// Our widgets as user widgets in the write dir's `LuaUI/`, no Touch overlay
    /// (`ArchiveOverlays = ASTC`), BAR's user widget switch on. BAR rooms only, by
    /// Settings (`-BarRoomTouch userWidgets` for test runs).
    case userWidgets
}

/// The touch widgets as user widgets. They come from the any-build Touch overlay the app
/// ships (`engine/games/bar-touch.sdz` in the bundle, built from widgets/ and game/ by
/// scripts/touch-overlay.sh), the same file the overlay path mounts: its
/// `luaui/widgets/*.lua` and `luaui/include/*.lua` are the widgets and includes, and
/// `user/luaui/widgets/*.lua` the widgets only this path runs (build-archive packs
/// widgets/user/ there, a path the engine never serves from an overlay); its keyed
/// overrides (`md5/...`) and LuaIntro and cursor files are not copied.
enum TouchWidgets {
    /// The bundle's engine data dir comes before the content dir in the engine's data dirs
    /// (Engine.swift), so the engine takes this copy over a `games/bar-touch.sdz` a content
    /// server may also list.
    static var archive: URL { AppPaths.engineResources.appendingPathComponent("games/bar-touch.sdz") }
    static var widgetsDir: URL { AppPaths.writeDir.appendingPathComponent("LuaUI/Widgets", isDirectory: true) }
    static var includeDir: URL { AppPaths.writeDir.appendingPathComponent("LuaUI/Include", isDirectory: true) }
    /// What the last install wrote, one write dir relative path a line, so the overlay
    /// path removes exactly those and nothing a player put there.
    static var record: URL { AppPaths.writeDir.appendingPathComponent("LuaUI/bar-app-touch-widgets.txt") }
    /// BAR's widget handler config (barwidgets.lua: `LuaUI/Config/<gameShortName>.lua`).
    static var handlerConfig: URL { AppPaths.writeDir.appendingPathComponent("LuaUI/Config/BYAR.lua") }
    /// Dev widgets that stay out of BAR's rooms (touch-controls.md, Perf Bench).
    static let skipped: Set<String> = ["perf_bench.lua"]

    /// The engine's `ArchiveOverlays` for a path: ASTC textures stay either way.
    static func overlays(_ path: TouchPath) -> String { path == .overlay ? "ASTC Touch" : "ASTC" }

    /// Before each game: the widgets in or out of the write dir, and the overlay setting.
    static func prepare(_ path: TouchPath, settings: URL) throws {
        // and the touch engine's settings for the path: touch to mouse and config caps
        // on for user widgets, off for the overlay (BarContent TouchEngineConfig)
        try SettingsMerge.set([("ArchiveOverlays", overlays(path))]
            + TouchEngineConfig.settings(userWidgets: path == .userWidgets), in: settings)
        switch path {
        case .overlay:
            let n = remove()
            AppLog.write("touch: overlay path, ArchiveOverlays = \(overlays(path))\(n > 0 ? ", \(n) user widget files removed" : "")")
        case .userWidgets:
            let n = try install()
            try allowUserWidgets()
            try reenableOnce()
            AppLog.write("touch: user widget path, ArchiveOverlays = \(overlays(path)), \(n) files in LuaUI from \(archive.lastPathComponent)")
        }
    }

    /// Writes the widgets and includes from the overlay archive; returns how many.
    @discardableResult
    static func install() throws -> Int {
        remove()
        guard FileManager.default.fileExists(atPath: archive.path) else {
            AppLog.write("touch: no \(archive.lastPathComponent) in the app, no touch widgets")
            return 0
        }
        let zip = try ZipArchive(contentsOf: archive)
        let fm = FileManager.default
        try fm.createDirectory(at: widgetsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: includeDir, withIntermediateDirectories: true)
        var written: [String] = []
        for e in zip.entries {
            guard let (dir, name) = target(e.path) else { continue }
            let url = dir.appendingPathComponent(name)
            try zip.read(e).write(to: url, options: .atomic)
            written.append(String(url.path.dropFirst(AppPaths.writeDir.path.count + 1)))
        }
        try (written.joined(separator: "\n") + "\n").write(to: record, atomically: true, encoding: .utf8)
        return written.count
    }

    /// Where an archive path goes in the write dir: widgets and includes only, flat,
    /// at BAR's own capitalisation (the archive's paths are lowercase).
    static func target(_ path: String) -> (URL, String)? {
        let p = path.lowercased()
        for (prefix, dir) in [("luaui/widgets/", widgetsDir), ("luaui/include/", includeDir),
                              ("user/luaui/widgets/", widgetsDir)] where p.hasPrefix(prefix) {
            let name = String(path.dropFirst(prefix.count))
            guard name.hasSuffix(".lua"), !name.contains("/"), !name.hasPrefix("."),
                  !skipped.contains(name.lowercased()) else { return nil }
            return (dir, name)
        }
        return nil
    }

    /// Takes out what the last install wrote; returns how many files.
    @discardableResult
    static func remove() -> Int {
        guard let text = try? String(contentsOf: record, encoding: .utf8) else { return 0 }
        var n = 0
        for line in text.split(separator: "\n") {
            let rel = String(line)
            // Only paths install writes.
            guard rel.hasPrefix("LuaUI/Widgets/") || rel.hasPrefix("LuaUI/Include/"), !rel.contains("..") else { continue }
            if (try? FileManager.default.removeItem(at: AppPaths.writeDir.appendingPathComponent(rel))) != nil { n += 1 }
        }
        try? FileManager.default.removeItem(at: record)
        return n
    }

    /// BAR widgets that the game widget Phone Widget Set of the Touch overlay switched off
    /// with DisableWidget from 0.23 (its ENABLE_ONCE list) and 0.24 to 0.27 turned
    /// on again from inside the game. The user widget path never runs that code, so a
    /// write dir last played on such an overlay would keep them off.
    static let turnedOffByOldOverlays = ["BuildETA", "Sensor Ranges Radar", "Sensor Ranges Sonar",
                                         "Defense Range GL4", "Attack Range GL4", "Sensor Ranges LOS"]
    /// Written once the first switch to the user widget path has done the reset.
    static var reenableMarker: URL { AppPaths.writeDir.appendingPathComponent("LuaUI/bar-app-user-path-reset") }

    /// The first time a write dir takes the user widget path: those widgets' stored
    /// `order = 0` entries go, so BAR starts them at its defaults. Once, with a marker;
    /// every other entry, the player's own choices among them, stays.
    static func reenableOnce() throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: reenableMarker.path) else { return }
        if let text = try? String(contentsOf: handlerConfig, encoding: .utf8) {
            let r = WidgetConfig.reenable(text, widgets: turnedOffByOldOverlays)
            if !r.reenabled.isEmpty {
                try r.text.write(to: handlerConfig, atomically: true, encoding: .utf8)
                AppLog.write("touch: first user widget game, turned back on: \(r.reenabled.joined(separator: ", "))")
            }
        }
        try fm.createDirectory(at: reenableMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: reenableMarker.path, contents: Data())
    }

    /// BAR's own user widget switch (the widget selector's "Allow user widgets") on.
    /// BAR keeps it in its handler config and treats a missing value as on, so only a
    /// stored `false` is changed.
    static func allowUserWidgets() throws {
        guard let text = try? String(contentsOf: handlerConfig, encoding: .utf8) else { return }
        let fixed = text.replacingOccurrences(of: #"(\[?"?allowUserWidgets"?\]?\s*=\s*)false"#,
                                              with: "$1true", options: .regularExpression)
        guard fixed != text else { return }
        try fixed.write(to: handlerConfig, atomically: true, encoding: .utf8)
        AppLog.write("touch: BAR's user widget switch was off, turned on")
    }
}
