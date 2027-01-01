import BarContent
import Foundation
import Metal
import UIKit

/// Converts BAR's and the maps' DXT textures to ASTC on the phone, once, after they
/// download (docs/graphics.md, Textures converted on the phone). iPhones before the
/// A17 Pro cannot sample BC, and Mesa keeps each DXT texture decompressed, about
/// 0.6 GB more in a game. The overlays it writes are the ones content/astc builds, so
/// the engine mounts them as it always has.
///
/// One job at a time on a background thread, one texture at a time. It stops when a
/// game starts and carries on after it; a kill or suspension loses at most the texture
/// in hand. Overlays a content server provides win: the phone makes none of the same
/// name and deletes its own when one appears.
///
/// Launch arguments: `-BarConvertTextures YES|NO` forces it on (the Simulator, whose
/// GPU samples BC) or off; `-BarTextureThreads N` astcenc threads (default 3);
/// `-BarTestDropServerASTC YES` deletes the content dir's ASTC overlays first, so the
/// phone's own conversion is what a test measures.
@MainActor @Observable
final class PhoneTextures {
    static let shared = PhoneTextures()

    /// The job in hand, for the lobby's panel; nil when idle.
    private(set) var progress: AstcProgress?

    /// Whether this phone needs converted textures at all.
    let needed: Bool
    @ObservationIgnored private let astc: AstcOverlays
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private let stop = StopFlag()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var background: UIBackgroundTaskIdentifier = .invalid
    /// Jobs that failed this launch, by description: a game no longer waits for them.
    @ObservationIgnored private var failed: Set<String> = []

    private init() {
        let d = UserDefaults.standard
        let bc = MTLCreateSystemDefaultDevice()?.supportsBCTextureCompression ?? false
        needed = d.object(forKey: "BarConvertTextures") != nil ? d.bool(forKey: "BarConvertTextures") : !bc
        var c = AstcConfiguration(writeDirectory: AppPaths.writeDir, otherDataDirectories: [AppPaths.contentDir])
        let t = d.integer(forKey: "BarTextureThreads")
        c.threads = t > 0 ? t : 3
        astc = AstcOverlays(configuration: c)
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                               queue: .main) { _ in MainActor.assumeIsolated { PhoneTextures.shared.wentAway() } }
    }

    /// After the launch steps: the game and maps are on the phone.
    func start() {
        guard !started else { kick(); return }
        started = true
        AppLog.write("textures: GPU samples BC \(!needed)\(needed ? ", converting DXT to ASTC on the phone" : ", nothing to convert")")
        guard needed else { return }
        if UserDefaults.standard.bool(forKey: "BarTestDropServerASTC") { dropServerOverlays() }
        kick()
    }

    /// New content came down (a BAR room's game or map): convert what it brought.
    func kick() {
        guard needed, started, !paused, worker == nil else { return }
        stop.set(false)
        let astc = astc, stop = stop
        let threads = astc.configuration.threads
        worker = Task.detached(priority: .utility) {
            for f in astc.removeShadowed() { AppLog.write("textures: removed the phone's \(f), the content server has it") }
            let jobs = astc.pendingJobs()
            if !jobs.isEmpty {
                AppLog.write("textures: \(jobs.count) to convert (\(jobs.map(\.description).joined(separator: ", "))), \(threads) threads")
            }
            for job in jobs {
                if stop.get() { break }
                let t0 = Date()
                let footprint0 = AppInfo.footprintMB()
                let sampler = PeakSampler()
                var last = Date.distantPast
                do {
                    let r = try astc.run(job, progress: { p in
                        let now = Date()
                        guard now.timeIntervalSince(last) > 0.5 || p.done == p.total else { return }
                        last = now
                        Task { @MainActor in PhoneTextures.shared.progress = p }
                    }, isCancelled: { stop.get() })
                    let peak = sampler.finish()
                    AppLog.write(String(format: "textures: %@ done in %.0f s: %@, %d converted, %d reused, %d skipped, memory %d MB before, peak %d MB, thermal %@",
                                        job.description, Date().timeIntervalSince(t0), r.overlayName, r.converted, r.reused,
                                        r.skipped, footprint0, peak, AppInfo.thermalState()))
                } catch is CancellationError {
                    _ = sampler.finish()
                    AppLog.write(String(format: "textures: %@ stopped after %.0f s, resumes later", job.description, Date().timeIntervalSince(t0)))
                    break
                } catch {
                    _ = sampler.finish()
                    AppLog.write("textures: \(job.description) failed: \(error)")
                    let what = job.description
                    await MainActor.run { _ = PhoneTextures.shared.failed.insert(what) }
                }
            }
            await MainActor.run {
                let s = PhoneTextures.shared
                s.progress = nil
                s.worker = nil
                s.endBackgroundTask()
            }
        }
    }

    // MARK: Before a game

    /// Whether a game on this map would start on converted textures: BAR's and the map's
    /// are done, or this phone needs none. A job that failed counts as done, so a bad
    /// texture never holds a game for good. Reads package lists off the main thread.
    func ready(map: String) async -> Bool {
        await waitingJobs(map: map).isEmpty
    }

    /// Converts what a game on this map needs (the map's textures and BAR's), then
    /// returns. Returns at once when nothing is left. The lobby shows the progress
    /// panel meanwhile (TexturePanel). Cancelling the calling task stops the wait, not
    /// the conversion.
    func prepare(map: String) async {
        guard needed else { return }
        if !started { start() }
        var logged = false
        while !Task.isCancelled {
            // A job is running: look again when it is done, not while it works.
            if worker != nil {
                try? await Task.sleep(nanoseconds: 500_000_000)
                continue
            }
            let left = await waitingJobs(map: map)
            if left.isEmpty { break }
            if !logged {
                logged = true
                AppLog.write("textures: the game on \(map) waits for \(left.map(\.description).joined(separator: ", "))")
            }
            kick()
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        if logged { AppLog.write("textures: \(map) ready, the game can start") }
    }

    /// The jobs a game on `map` waits for, less the ones that failed this launch.
    private func waitingJobs(map: String) async -> [AstcJob] {
        guard needed else { return [] }
        let astc = astc, failed = failed
        return await Task.detached(priority: .userInitiated) {
            astc.pendingJobs(forMap: Self.archive(map: map, astc: astc)).filter { !failed.contains($0.description) }
        }.value
    }

    /// A map's archive by its name: from BAR's mirrors, the content server, or by file
    /// name (BAR's archives are the lowercased name with underscores).
    private nonisolated static func archive(map: String, astc: AstcOverlays) -> URL? {
        if let u = OfficialFiles.shared.content.mapFile(named: map) { return u }
        if let u = MapFiles.shared.url(mapNamed: map) { return u }
        let stem = map.lowercased().replacingOccurrences(of: " ", with: "_")
        return astc.mapArchives().first { $0.deletingPathExtension().lastPathComponent.lowercased() == stem }
    }

    /// For callers outside the main actor (the game session).
    nonisolated static func onMain(_ f: @escaping @MainActor (PhoneTextures) -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { f(PhoneTextures.shared) }
        } else {
            DispatchQueue.main.async { f(PhoneTextures.shared) }
        }
    }

    /// A game starts: nothing converts during its load or play. The texture in hand
    /// finishes first (a second or two).
    func pause() {
        paused = true
        if worker != nil {
            stop.set(true)
            AppLog.write("textures: paused for a game")
        }
    }

    /// The game is over: carry on.
    func resume() {
        paused = false
        kick()
    }

    /// iOS suspends the app soon after it leaves: finish the texture in hand, then stop.
    private func wentAway() {
        guard worker != nil, background == .invalid else { return }
        background = UIApplication.shared.beginBackgroundTask(withName: "textures") {
            MainActor.assumeIsolated {
                let s = PhoneTextures.shared
                s.stop.set(true)
                s.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }

    private func dropServerOverlays() {
        let games = AppPaths.contentDir.appendingPathComponent("games", isDirectory: true)
        let list = (try? FileManager.default.contentsOfDirectory(atPath: games.path)) ?? []
        for f in list where f.hasSuffix("astc.sdz") {
            try? FileManager.default.removeItem(at: games.appendingPathComponent(f))
            AppLog.write("textures: test, removed the content server's \(f)")
        }
    }

    /// The highest footprint while a job runs, read every 0.2 s.
    final class PeakSampler: @unchecked Sendable {
        private let lock = NSLock()
        private var peak = AppInfo.footprintMB()
        private let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))

        init() {
            timer.schedule(deadline: .now(), repeating: 0.2)
            timer.setEventHandler { [weak self] in
                guard let self else { return }
                let m = AppInfo.footprintMB()
                self.lock.lock(); self.peak = max(self.peak, m); self.lock.unlock()
            }
            timer.resume()
        }

        func finish() -> Int {
            timer.cancel()
            lock.lock(); defer { lock.unlock() }
            return max(peak, AppInfo.footprintMB())
        }
    }

    /// Readable from the worker thread.
    final class StopFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set(_ v: Bool) { lock.lock(); value = v; lock.unlock() }
        func get() -> Bool { lock.lock(); defer { lock.unlock() }; return value }
    }
}
