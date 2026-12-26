import Foundation
import Metal

/// Launch-time quality tier (docs/quality.md). At each join the app picks a tier
/// from the memory it may use and the GPU, or takes the player's choice from the
/// join screen, and writes that tier's values from tiers.cfg into the engine's
/// springsettings.cfg.
enum QualityTier: String, CaseIterable {
    case low, medium, high
    var title: String { rawValue.capitalized }
}

/// The phone, as the tier rule sees it.
struct DeviceClass {
    var availableMB: Int
    var gpuFamily: Int
    var model: String

    static func current() -> DeviceClass {
        // Test hook: -BarFakeAvailableMB 2303 stands in for a phone in the Simulator,
        // where os_proc_available_memory reports nothing useful.
        let fake = UserDefaults.standard.integer(forKey: "BarFakeAvailableMB")
        return DeviceClass(availableMB: fake > 0 ? fake : AppInfo.availableMemoryMB(),
                           gpuFamily: appleGPUFamily(), model: modelIdentifier())
    }

    /// The highest Apple GPU family the device supports: 7 is the A14, 8 the A15 and
    /// A16, 9 the A17 Pro and later. 0 when there is no Metal device.
    static func appleGPUFamily() -> Int {
        guard let dev = MTLCreateSystemDefaultDevice() else { return 0 }
        let families: [(MTLGPUFamily, Int)] = [(.apple9, 9), (.apple8, 8), (.apple7, 7), (.apple6, 6),
                                               (.apple5, 5), (.apple4, 4)]
        return families.first { dev.supportsFamily($0.0) }?.1 ?? 0
    }

    /// iPhone13,2 for an iPhone 12, iPhone15,4 for an iPhone 15.
    static func modelIdentifier() -> String {
        if let sim = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return sim }
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.machine", &buf, &size, nil, 0)
        return String(cString: buf)
    }
}

/// tiers.cfg, parsed: the [auto] thresholds and each tier's settings in file order.
struct QualityTable {
    var auto: [String: Int] = [:]
    var tiers: [QualityTier: [(key: String, value: String)]] = [:]

    static func bundled() -> QualityTable? {
        guard let url = Bundle.main.url(forResource: "tiers", withExtension: "cfg"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return parse(text)
    }

    static func parse(_ text: String) -> QualityTable {
        var t = QualityTable()
        var section = ""
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                section = String(line.dropFirst().dropLast()).lowercased()
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let k = line[..<eq].trimmingCharacters(in: .whitespaces)
            let v = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if section == "auto" {
                t.auto[k] = Int(v)
            } else if let tier = QualityTier(rawValue: section) {
                t.tiers[tier, default: []].append((k, v))
            }
        }
        return t
    }

    /// The lower of the memory tier and the GPU tier.
    func pick(for d: DeviceClass) -> QualityTier {
        func tier(_ x: Int, low: String, medium: String) -> QualityTier {
            if x < auto[low] ?? 3000 { return .low }
            if x < auto[medium] ?? 5000 { return .medium }
            return .high
        }
        let byMemory = tier(d.availableMB, low: "low_below_mb", medium: "medium_below_mb")
        // No Metal family found (should not happen on a phone): judge by memory alone.
        let byGPU = d.gpuFamily == 0 ? .high
            : tier(d.gpuFamily, low: "low_gpu_family_below", medium: "medium_gpu_family_below")
        let order = QualityTier.allCases
        return order[min(order.firstIndex(of: byMemory)!, order.firstIndex(of: byGPU)!)]
    }
}

enum Quality {
    /// The join screen's choice: nil is Auto. `-BarQuality low` on the command line too.
    static var choice: QualityTier? {
        get { UserDefaults.standard.string(forKey: "BarQuality").flatMap(QualityTier.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue ?? "auto", forKey: "BarQuality") }
    }

    /// What Auto picks on this phone, for the join screen's label.
    static func autoTier() -> QualityTier {
        QualityTable.bundled()?.pick(for: .current()) ?? .low
    }

    /// Writes the chosen tier into the engine's settings file. Called before each launch.
    static func apply(to settings: URL) throws {
        guard let table = QualityTable.bundled() else {
            AppLog.write("quality: no tiers.cfg in the bundle, profile values kept")
            return
        }
        let dev = DeviceClass.current()
        let auto = table.pick(for: dev)
        let tier = choice ?? auto
        var pairs = table.tiers[tier] ?? []
        pairs.append(("BarQualityTier", tier.rawValue))
        try SettingsMerge.set(pairs, in: settings)
        AppLog.write("quality: tier \(tier.rawValue) (\(choice == nil ? "auto" : "chosen"); auto picks \(auto.rawValue) "
                     + "for \(dev.availableMB) MB, GPU family \(dev.gpuFamily), \(dev.model)), \(pairs.count) settings")
        // BC (DXT) textures: when false, Mesa stores every DDS and map tile decompressed
        // (docs/graphics.md "BC textures on iPhone").
        AppLog.write("gpu: BC textures \(MTLCreateSystemDefaultDevice()?.supportsBCTextureCompression ?? false)")
    }
}

/// Writes the app's memory figures to bar-memory.txt in the write dir once a second,
/// for the quality governor widget, which reads it with VFS.LoadFile. One line:
/// "footprint_mb available_mb presents thermal".
enum MemoryFile {
    private static var timer: DispatchSourceTimer?

    static func start() {
        guard timer == nil else { return }
        let url = AppPaths.writeDir.appendingPathComponent("bar-memory.txt")
        // A copy in LuaUI/Config, the only place BAR lets a user widget read
        // (perf_bench.lua); the game's own widgets read the first.
        let userDir = AppPaths.writeDir.appendingPathComponent("LuaUI/Config")
        try? FileManager.default.createDirectory(at: userDir, withIntermediateDirectories: true)
        let userURL = userDir.appendingPathComponent("bar-memory.txt")
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "bar.memfile"))
        t.schedule(deadline: .now(), repeating: .seconds(1))
        t.setEventHandler {
            // Third field: frames presented so far (perf_bench.lua turns it into presents
            // per second). Readers that take the first two numbers are unaffected.
            let presents = Int(bar_display_frames())  // 0 in the headless build
            // Fourth field: iOS's thermal state as 0 to 3 (AppInfo.thermalLevel); from 2 the
            // governor stops the radar coverage sheet's animation (quality.md).
            let line = "\(AppInfo.footprintMB()) \(AppInfo.availableMemoryMB()) \(presents) \(AppInfo.thermalLevel())\n"
            try? Data(line.utf8).write(to: url, options: .atomic)
            try? Data(line.utf8).write(to: userURL, options: .atomic)
        }
        t.resume()
        timer = t
    }

    /// After the engine has stopped: nothing reads the file any more.
    static func stop() {
        timer?.cancel()
        timer = nil
    }
}

extension SettingsMerge {
    /// Sets each key to its value: an existing line for the key (any case) is replaced,
    /// a missing key is added at the end.
    static func set(_ pairs: [(key: String, value: String)], in url: URL) throws {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let want = Dictionary(pairs.map { ($0.key.lowercased(), "\($0.key) = \($0.value)") },
                              uniquingKeysWith: { _, b in b })
        var seen = Set<String>()
        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        for (i, line) in lines.enumerated() {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard !t.hasPrefix("#"), let eq = t.firstIndex(of: "=") else { continue }
            let k = t[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            if let new = want[k] { lines[i] = new; seen.insert(k) }
        }
        for p in pairs where !seen.contains(p.key.lowercased()) {
            seen.insert(p.key.lowercased())
            lines.append(want[p.key.lowercased()]!)
        }
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
