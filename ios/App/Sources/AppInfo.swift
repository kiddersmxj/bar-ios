import Foundation
import os

enum AppInfo {
    static var variant: String { Bundle.main.object(forInfoDictionaryKey: "BarVariant") as? String ?? "?" }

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
    /// The manifest BarContent caches after a sync.
    static var cachedManifest: URL { contentDir.appendingPathComponent(".bar-sync/manifest.json") }
}

/// Settings screen values, remembered between launches. Launch arguments override
/// them (`-BarName armjoin`), which is how the simulator test drives the app.
enum Settings {
    static let defaultHost = "game-host.example.invalid"
    static let defaultPort = 8452
    static let defaultContentURL = "https://bar.example.invalid/manifest.json"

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
    static var contentURL: URL {
        d.string(forKey: "BarContentURL").flatMap(URL.init(string:)) ?? URL(string: defaultContentURL)!
    }
    /// Test hook: join with the remembered settings as soon as the join screen shows.
    static var autoJoin: Bool { d.bool(forKey: "BarAutoJoin") }
}

/// A small log of the app's own events, next to the engine's infolog.txt.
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
