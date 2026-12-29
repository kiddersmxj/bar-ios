import BarContent
import Foundation

/// How the phone's touch controls reach a game (docs/mobile-game.md, Touch in BAR rooms).
enum TouchPath: String {
    /// The Touch overlay: our widgets load as game widgets (Recoil astc-overlay,
    /// `ArchiveOverlays = ASTC Touch`). Our server's game always, BAR rooms by default.
    case overlay
    /// Our widgets as user widgets in the write dir's `LuaUI/`, no Touch overlay
    /// (`ArchiveOverlays = ASTC`), BAR's user widget switch on. BAR rooms only, by
    /// Settings (`-BarRoomTouch userWidgets` for test runs).
    case userWidgets
}

/// The touch widgets as user widgets. They come from the any-build Touch overlay the
/// own server manifest already lists (`games/bar-touch.sdz` in the content dir), so a widget
/// fix reaches phones with the next overlay deploy and content sync, no app build: its
/// `luaui/widgets/*.lua` and `luaui/include/*.lua` are the widgets and includes; its
/// keyed overrides (`md5/...`) and LuaIntro and cursor files are not copied.
enum TouchWidgets {
    static var archive: URL { AppPaths.contentDir.appendingPathComponent("games/bar-touch.sdz") }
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
        try SettingsMerge.set([("ArchiveOverlays", overlays(path))], in: settings)
        switch path {
        case .overlay:
            let n = remove()
            AppLog.write("touch: overlay path, ArchiveOverlays = \(overlays(path))\(n > 0 ? ", \(n) user widget files removed" : "")")
        case .userWidgets:
            let n = try install()
            try allowUserWidgets()
            AppLog.write("touch: user widget path, ArchiveOverlays = \(overlays(path)), \(n) files in LuaUI from \(archive.lastPathComponent)")
        }
    }

    /// Writes the widgets and includes from the overlay archive; returns how many.
    @discardableResult
    static func install() throws -> Int {
        remove()
        guard FileManager.default.fileExists(atPath: archive.path) else {
            AppLog.write("touch: no \(archive.lastPathComponent) in the content dir, no touch widgets")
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
        for (prefix, dir) in [("luaui/widgets/", widgetsDir), ("luaui/include/", includeDir)] where p.hasPrefix(prefix) {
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
