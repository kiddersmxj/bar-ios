import BarContent
import Foundation
import QuartzCore
import UIKit

/// The engine linked into the app. One per build, picked by `scripts/build.sh`
/// (ENGINE=gfx, the default, or ENGINE=headless): both are the same engine code
/// with different main loops, so they cannot share one binary.
protocol GameEngine: AnyObject {
    var name: String { get }
    /// True when the engine draws into `GameView.metalLayer`.
    var rendersToLayer: Bool { get }
    /// Runs one game on the calling thread and returns the engine's exit code.
    /// `layer` is nil for an engine that does not render.
    func run(arguments: [String], layer: CAMetalLayer?) -> Int32
}

/// Calls the engine's main with `arguments` as argv.
///
/// The engine's flag parser (gflags, `remove_flags`) rewrites argv in place: it copies
/// argv[0] over the slot of the last flag value, so after the call argv[0] appears
/// twice and the `--write-dir` value not at all. Freeing what argv held afterwards freed
/// argv[0] twice, and malloc aborted the app (signal 6) every time a game ended cleanly,
/// Leave game in the game menu included. So the strings are freed from a copy of the pointers taken
/// before the call (docs/building.md).
func callEngineMain(_ arguments: [String]) -> Int32 {
    let owned: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
    defer { owned.forEach { free($0) } }
    var argv = owned + [nil]
    return bar_engine_main(Int32(arguments.count), &argv)
}

final class HeadlessEngine: GameEngine {
    let name = "spring-headless"
    let rendersToLayer = false

    func run(arguments: [String], layer: CAMetalLayer?) -> Int32 {
        callEngineMain(arguments)
    }
}

/// The graphical engine (`spring`): draws through Mesa (zink on MoltenVK) into the
/// layer, see BarDisplay.m and docs/graphics.md.
final class GraphicalEngine: GameEngine {
    let name = "spring"
    let rendersToLayer = true

    func run(arguments: [String], layer: CAMetalLayer?) -> Int32 {
        guard let layer else { return 1 }
        // GL 4.6 compatibility from zink (it reports 2.1 on Metal drivers otherwise),
        // and zink starting on MoltenVK without nullDescriptor (Mesa patch 0002).
        setenv("MESA_GL_VERSION_OVERRIDE", "4.6COMPAT", 0)
        setenv("MESA_GLSL_VERSION_OVERRIDE", "460", 0)
        setenv("MESA_LOADER_DRIVER_OVERRIDE", "zink", 0)
        setenv("ZINK_ALLOW_NO_NULL_DESCRIPTOR", "1", 0)
        // Shader caches, docs/graphics.md. One game writes about 6 MB;
        // the cap stops it growing past that by much.
        setenv("MESA_SHADER_CACHE_DIR", AppPaths.prepareShaderCache().path, 0)
        setenv("MESA_SHADER_CACHE_MAX_SIZE", "64M", 0)
        // MoltenVK without its command encoding pools: 110 to 140 MB less system malloc
        // in a late 2v2 on the Mac, frame rate unchanged (docs/graphics.md, Phone memory
        // budget, round three).
        setenv("MVK_CONFIG_USE_COMMAND_POOLING", "0", 0)
        #if targetEnvironment(simulator)
        // The Simulator's Metal has no base instance drawing: MoltenVK logs an error for
        // every such draw, hundreds of thousands a game, which stalls the engine.
        setenv("MVK_CONFIG_LOG_LEVEL", "0", 0)
        #else
        setenv("MVK_CONFIG_LOG_LEVEL", "1", 0)
        #endif
        var size = CGSize.zero
        var scale = 3.0
        DispatchQueue.main.sync {
            size = layer.bounds.size
            scale = Double(UIScreen.main.nativeScale)
        }
        bar_display_attach(Unmanaged.passUnretained(layer).toOpaque(), Int32(size.width), Int32(size.height), scale)
        let code = callEngineMain(arguments)
        // The old layer's surface goes, so the next game can draw into a new one.
        bar_display_detach()
        return code
    }
}

enum Engines {
    #if BAR_GFX
    static let linked: GameEngine = GraphicalEngine()
    #else
    static let linked: GameEngine = HeadlessEngine()
    #endif
}

/// One join: writes the start script and the engine's environment, then runs the
/// engine on its own thread.
struct EngineLaunch {
    var host: String
    var port: Int
    var playerName: String
    /// The lobby's script password for this player; nil when joining a host directly.
    var scriptPassword: String? = nil
    /// An offline game instead of a join; host and port are then unused.
    var skirmish: Skirmish? = nil
    /// A room on BAR's official lobby: the touch path follows Settings.barRoomTouch.
    /// Every other game keeps the Touch overlay (TouchWidgets.swift).
    var barRoom = false

    /// Client start script (docs/lobby.md), with the lobby's password when there is
    /// one.
    var startScript: String {
        let pw = scriptPassword.map { "\tMyPasswd=\($0);\n" } ?? ""
        return """
        [GAME]
        {
        \tHostIP=\(host);
        \tHostPort=\(port);
        \tIsHost=0;
        \tMyPlayerName=\(playerName);
        \(pw)}

        """
    }

    /// The engine's arguments, and whether the game is offline (the phone hosts it).
    func prepare(safeArea insets: UIEdgeInsets) throws -> (args: [String], offline: Bool) {
        let fm = FileManager.default
        try fm.createDirectory(at: AppPaths.writeDir, withIntermediateDirectories: true)
        try startScript.write(to: AppPaths.startScript, atomically: true, encoding: .utf8)
        // Keep the last game's log; the game screen reads the new one from the start.
        let prev = AppPaths.writeDir.appendingPathComponent("infolog.prev.txt")
        try? fm.removeItem(at: prev)
        try? fm.moveItem(at: AppPaths.infolog, to: prev)
        // The phone profile goes in on first start. Later, only settings it has that the
        // file lacks are added, so options changed in game stick.
        let settings = AppPaths.writeDir.appendingPathComponent("springsettings.cfg")
        if let bundled = Bundle.main.url(forResource: "springsettings", withExtension: "cfg") {
            if !fm.fileExists(atPath: settings.path) {
                try fm.copyItem(at: bundled, to: settings)
            } else {
                try SettingsMerge.addMissing(from: bundled, to: settings)
            }
        }
        // The quality tier's values go over the profile's at every join (Quality.swift).
        try Quality.apply(to: settings)
        // The Touch overlay, or our widgets as user widgets in BAR's rooms when chosen.
        try TouchWidgets.prepare(barRoom && skirmish == nil ? Settings.barRoomTouch : .overlay, settings: settings)
        // The screen's safe area, for the HUD (widgets/Include/mobile_safe.lua): points,
        // as UIKit reports them for the game screen once it has turned to landscape.
        try SettingsMerge.set([
            ("TouchSafeInsetLeft", String(format: "%.0f", insets.left)),
            ("TouchSafeInsetRight", String(format: "%.0f", insets.right)),
            ("TouchSafeInsetTop", String(format: "%.0f", insets.top)),
            ("TouchSafeInsetBottom", String(format: "%.0f", insets.bottom)),
        ], in: settings)
        AppLog.write("safe area \(insets.left) \(insets.right) \(insets.top) \(insets.bottom) pt")
        // A content server's Touch overlays are never mounted: the engine would take a
        // build-specific one over the app's (the launch sync removes them too; BarContent
        // ContentSync.removeTouchOverlays).
        let dropped = ContentSync.removeTouchOverlays(in: AppPaths.contentDir)
        if !dropped.isEmpty { AppLog.write("touch: removed the content server's \(dropped.joined(separator: ", "))") }
        // The bundle's engine data (base content and the Touch overlay) first, then the
        // content dir. The write
        // dir is passed on the command line and is not inside either. SPRING_ISOLATED must
        // stay unset (the engine reads it as a path).
        setenv("SPRING_DATADIR", AppPaths.engineResources.path + ":" + AppPaths.contentDir.path, 1)
        unsetenv("SPRING_ISOLATED")
        unsetenv("SPRING_WRITEDIR")
        // The AI code is in the app's Frameworks folder (Recoil ios-0006, docs/content.md).
        if let fw = Bundle.main.privateFrameworksPath,
           fm.fileExists(atPath: fw + "/AIInterface.framework") {
            setenv("BAR_AI_FRAMEWORKS", fw, 1)
        }
        // The engine adds the working directory as a data dir; make it the write dir, not "/".
        fm.changeCurrentDirectoryPath(AppPaths.writeDir.path)
        // Test hook: `-BarDemo FILE` (a path in the write dir, or absolute) plays that demo
        // instead of joining. Used by scripts/perf-run.sh (docs/building.md).
        if let demo = UserDefaults.standard.string(forKey: "BarDemo"), !demo.isEmpty {
            let path = demo.hasPrefix("/") ? demo : AppPaths.writeDir.appendingPathComponent(demo).path
            AppLog.write("demo playback: \(path)")
            AwayPause.remove()
            return ([Engines.linked.name, "--write-dir", AppPaths.writeDir.path, path], false)
        }
        // An offline game (docs/content.md): the engine hosts it and runs BARb itself.
        if let s = skirmish ?? Skirmish.fromLaunchArguments(playerName: playerName) {
            let url = AppPaths.writeDir.appendingPathComponent("skirmish.txt")
            try s.startScript.write(to: url, atomically: true, encoding: .utf8)
            AppLog.write("skirmish: \(s.game) on \(s.map), \(s.side) against BARb \(s.aiProfile) \(s.aiSide)"
                         + (s.allyAI ? ", BARb ally" : "") + (s.watch ? ", watching BARb against BARb" : ""))
            // Away from the app pauses it (GameSession.swift, docs/content.md).
            try AwayPause.install()
            return ([Engines.linked.name, "--write-dir", AppPaths.writeDir.path, url.path], true)
        }
        AwayPause.remove()
        return ([Engines.linked.name, "--write-dir", AppPaths.writeDir.path, AppPaths.startScript.path], false)
    }
}

/// Runs the engine, one game at a time. A game that has ended can be followed by
/// another in the same process (docs/building.md): the engine's own
/// shutdown frees its state, Recoil `restart-0001` closes the infolog and resets what
/// shutdown left behind, and BarDisplay.m drops the old layer's surface.
final class EngineHost {
    static let shared = EngineHost()
    /// True from start until the engine has returned.
    private(set) var running = false
    /// Games started since the app opened.
    private(set) var runs = 0
    private(set) var exitCode: Int32?
    /// The running (or last) game is offline: the engine hosts it.
    private(set) var offline = false

    func start(_ launch: EngineLaunch, layer: CAMetalLayer?, safeArea: UIEdgeInsets,
               onExit: @escaping (Int32) -> Void) throws {
        precondition(Thread.isMainThread)
        guard !running else { throw EngineError.running }
        let (args, offline) = try launch.prepare(safeArea: safeArea)
        self.offline = offline
        running = true
        runs += 1
        exitCode = nil
        AppLog.write("engine \(Engines.linked.name) start: \(launch.playerName)@\(launch.host):\(launch.port), "
                     + "game \(runs) since launch, memory \(AppInfo.footprintMB()) MB, "
                     + "available memory \(AppInfo.availableMemoryMB()) MB")
        MemoryWatch.start()
        ThermalWatch.start()
        MemoryFile.start()
        let engine = Engines.linked
        let t = Thread {
            let code = engine.run(arguments: args, layer: layer)
            AppLog.write("engine exit \(code), memory \(AppInfo.footprintMB()) MB, "
                         + "available \(AppInfo.availableMemoryMB()) MB")
            DispatchQueue.main.async {
                MemoryFile.stop()
                self.exitCode = code
                self.running = false
                onExit(code)
            }
        }
        t.name = "engine"
        // The engine expects a main-thread sized stack; secondary threads get 512 KB.
        t.stackSize = 64 << 20
        t.qualityOfService = .userInteractive
        t.start()
    }
}

enum EngineError: Error, CustomStringConvertible {
    case running
    var description: String { "A game is already running." }
}

/// Adds `Key = value` lines from the bundled profile whose key the write dir's
/// springsettings.cfg does not have. Existing values are left alone.
enum SettingsMerge {
    static func keys(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { continue }
            let k = t[..<eq].trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { out[k.lowercased()] = t }
        }
        return out
    }

    static func addMissing(from bundled: URL, to current: URL) throws {
        let have = keys(try String(contentsOf: current, encoding: .utf8))
        let want = keys(try String(contentsOf: bundled, encoding: .utf8))
        let missing = want.filter { have[$0.key] == nil }.map(\.value).sorted()
        guard !missing.isEmpty else { return }
        var text = try String(contentsOf: current, encoding: .utf8)
        if !text.hasSuffix("\n") { text += "\n" }
        text += missing.joined(separator: "\n") + "\n"
        try text.write(to: current, atomically: true, encoding: .utf8)
        AppLog.write("settings: added \(missing.count) from the phone profile")
    }
}
