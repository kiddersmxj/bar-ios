import Foundation
import QuartzCore

/// The engine linked into the app. Today only spring-headless (no rendering), for
/// joining and checking sync. The graphical engine slots in here: a second
/// implementation that takes the CAMetalLayer from GameView and draws into it.
protocol GameEngine: AnyObject {
    var name: String { get }
    /// True when the engine draws into `GameView.metalLayer`.
    var rendersToLayer: Bool { get }
    /// Runs one game on the calling thread and returns the engine's exit code.
    /// `layer` is nil for an engine that does not render.
    func run(arguments: [String], layer: CAMetalLayer?) -> Int32
}

final class HeadlessEngine: GameEngine {
    let name = "spring-headless"
    let rendersToLayer = false

    func run(arguments: [String], layer: CAMetalLayer?) -> Int32 {
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        return bar_engine_main(Int32(arguments.count), &argv)
    }
}

enum Engines {
    /// Seam for the graphical engine: replace with the build that renders.
    static let linked: GameEngine = HeadlessEngine()
}

/// One join: writes the start script and the engine's environment, then runs the
/// engine on its own thread.
struct EngineLaunch {
    var host: String
    var port: Int
    var playerName: String

    /// Client script, as `bar-script client` prints it (docs/server.md).
    var startScript: String {
        """
        [GAME]
        {
        \tHostIP=\(host);
        \tHostPort=\(port);
        \tIsHost=0;
        \tMyPlayerName=\(playerName);
        }

        """
    }

    func prepare() throws -> [String] {
        let fm = FileManager.default
        try fm.createDirectory(at: AppPaths.writeDir, withIntermediateDirectories: true)
        try startScript.write(to: AppPaths.startScript, atomically: true, encoding: .utf8)
        // Keep the last game's log; the game screen reads the new one from the start.
        let prev = AppPaths.writeDir.appendingPathComponent("infolog.prev.txt")
        try? fm.removeItem(at: prev)
        try? fm.moveItem(at: AppPaths.infolog, to: prev)
        // The phone profile goes in on first start only, so options changed in game stick.
        let settings = AppPaths.writeDir.appendingPathComponent("springsettings.cfg")
        if !fm.fileExists(atPath: settings.path),
           let bundled = Bundle.main.url(forResource: "springsettings", withExtension: "cfg") {
            try fm.copyItem(at: bundled, to: settings)
        }
        // The content dir first, then the bundle's base content. The write dir is passed
        // on the command line and is not inside either. SPRING_ISOLATED must stay unset
        // (operations.md: it is read as a path).
        setenv("SPRING_DATADIR", AppPaths.contentDir.path + ":" + AppPaths.engineResources.path, 1)
        unsetenv("SPRING_ISOLATED")
        unsetenv("SPRING_WRITEDIR")
        // The engine adds the working directory as a data dir; make it the write dir, not "/".
        fm.changeCurrentDirectoryPath(AppPaths.writeDir.path)
        return [Engines.linked.name, "--write-dir", AppPaths.writeDir.path, AppPaths.startScript.path]
    }
}

/// Runs the engine once per process: it keeps global state and cannot start twice.
final class EngineHost {
    static let shared = EngineHost()
    private(set) var started = false
    private(set) var exitCode: Int32?

    func start(_ launch: EngineLaunch, layer: CAMetalLayer?, onExit: @escaping (Int32) -> Void) throws {
        precondition(Thread.isMainThread)
        guard !started else { throw EngineError.alreadyRan }
        let args = try launch.prepare()
        started = true
        AppLog.write("engine \(Engines.linked.name) start: \(launch.playerName)@\(launch.host):\(launch.port), "
                     + "available memory \(AppInfo.availableMemoryMB()) MB")
        let engine = Engines.linked
        let t = Thread {
            let code = engine.run(arguments: args, layer: layer)
            AppLog.write("engine exit \(code)")
            DispatchQueue.main.async {
                self.exitCode = code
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
    case alreadyRan
    var description: String { "The engine already ran in this session. Close the app and open it again." }
}
