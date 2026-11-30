import BarContent
import UIKit

/// Screen 1: bring the game and maps in line with the content server, then hand over
/// to the join screen. BarContent resumes partial files and only fetches what changed.
final class ContentViewController: ShellViewController {
    private let titleLabel = UILabel()
    private let statusLabel = UILabel()
    private let detailLabel = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let retryButton = UIButton(type: .system)
    private var task: Task<Void, Never>?
    private var failed = false
    private var spaceChecked = false
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        titleLabel.text = "Beyond All Reason"
        titleLabel.font = .systemFont(ofSize: 28, weight: .bold)
        statusLabel.font = .systemFont(ofSize: 17)
        detailLabel.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        detailLabel.numberOfLines = 0
        for l in [titleLabel, statusLabel, detailLabel] {
            l.textColor = .white
            l.textAlignment = .center
        }
        detailLabel.textColor = .lightGray
        retryButton.setTitle("Retry", for: .normal)
        retryButton.titleLabel?.font = .systemFont(ofSize: 20, weight: .semibold)
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(retry), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, statusLabel, progress, detailLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        // Portrait (ShellViewController): the full width of the safe area, less margins.
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: guide.centerYAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(becameActive),
                                               name: UIApplication.didBecomeActiveNotification, object: nil)
        start()
    }

    /// Back from the background after a failure (often a dropped connection): try again.
    @objc private func becameActive() { if failed { start() } }
    @objc private func retry() { start() }

    private func start() {
        task?.cancel()
        failed = false
        spaceChecked = false
        retryButton.isHidden = true
        statusLabel.text = "Checking game content"
        detailLabel.text = Settings.contentURL.host ?? ""
        progress.progress = 0
        // A quick app switch should not cost the sync; iOS gives about 30 s.
        if backgroundTask == .invalid {
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "content sync") { [weak self] in
                self?.endBackgroundTask()
            }
        }
        let cfg = SyncConfiguration(manifestURL: Settings.contentURL, contentDirectory: AppPaths.contentDir)
        task = Task { [weak self] in
            let syncer = ContentSync(configuration: cfg)
            do {
                let report = try await syncer.sync { p in
                    Task { @MainActor in self?.show(p) }
                }
                await MainActor.run { self?.finished(report) }
            } catch is CancellationError {
            } catch {
                await MainActor.run { self?.failed(error) }
            }
        }
    }

    private func show(_ p: SyncProgress) {
        guard !failed else { return }
        // Once the download size is known, stop at once if it cannot fit.
        if p.phase == .downloading, p.bytesTotal > 0, !spaceChecked {
            spaceChecked = true
            let need = p.bytesTotal - p.bytesDone + ContentViewController.spareBytes
            if let free = ContentViewController.freeBytes(), free < need {
                task?.cancel()
                noSpace(need: need, free: free)
                return
            }
        }
        switch p.phase {
        case .manifest: statusLabel.text = "Fetching the file list"
        case .checking, .verifying: statusLabel.text = "Checking files on the phone"
        case .downloading: statusLabel.text = "Downloading game content"
        case .deleting: statusLabel.text = "Removing old files"
        case .done: statusLabel.text = "Content up to date"
        }
        if p.bytesTotal > 0 {
            progress.progress = Float(Double(p.bytesDone) / Double(p.bytesTotal))
            detailLabel.text = String(format: "%.0f of %.0f MB, %d of %d files",
                                      Double(p.bytesDone) / 1e6, Double(p.bytesTotal) / 1e6,
                                      p.filesDone, p.filesTotal)
                + (p.filesFailed > 0 ? ", \(p.filesFailed) failed" : "")
        }
    }

    private func finished(_ r: SyncReport) {
        endBackgroundTask()
        AppLog.write("content \(r.upToDate ? "up to date" : "synced"): manifest \(r.manifestID.prefix(12)), "
            + "\(r.downloadedFiles) files \(r.downloadedBytes) bytes downloaded, \(r.deletedFiles) deleted, "
            + String(format: "%.1f s", r.seconds) + (r.manifestFromCache ? ", cached manifest" : ""))
        progress.progress = 1
        statusLabel.text = "Content up to date"
        swap(to: JoinViewController(game: GameInfo.load()))
    }

    /// Room kept free beyond the download: the engine's cache, shaders and logs.
    static let spareBytes: Int64 = 300_000_000

    static func freeBytes() -> Int64? {
        let v = try? AppPaths.writeDir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage
    }

    private func noSpace(need: Int64, free: Int64?) {
        endBackgroundTask()
        failed = true
        let freeText = free.map { String(format: "%.1f GB", Double($0) / 1e9) } ?? "too little"
        AppLog.write("content sync stopped: not enough space, need \(need) bytes, free \(free ?? -1)")
        statusLabel.text = "Not enough space on the phone"
        detailLabel.text = String(format: "The game needs %.1f GB more; %@ is free.\n", Double(need) / 1e9, freeText)
            + "Free some space (Settings, General, iPhone Storage), then tap Retry."
        retryButton.isHidden = false
    }

    private static func isOutOfSpace(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSCocoaErrorDomain && e.code == NSFileWriteOutOfSpaceError)
            || (e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC))
            || (e.userInfo[NSUnderlyingErrorKey] as? Error).map(isOutOfSpace) ?? false
    }

    private func failed(_ error: Error) {
        if ContentViewController.isOutOfSpace(error) {
            noSpace(need: ContentViewController.spareBytes, free: ContentViewController.freeBytes())
            return
        }
        endBackgroundTask()
        failed = true
        AppLog.write("content sync failed: \(error)")
        statusLabel.text = "Could not get the game content"
        detailLabel.text = "\(error)\nDownloaded files are kept; Retry carries on from there."
        retryButton.isHidden = false
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTask)
            backgroundTask = .invalid
        }
    }
}

/// Game and map names from the manifest BarContent cached, for display.
struct GameInfo {
    var game = "?"
    var map = "?"
    var engine = "?"

    static func load() -> GameInfo {
        struct M: Decodable { var game: String?; var map: String?; var engine: String? }
        guard let data = try? Data(contentsOf: AppPaths.cachedManifest),
              let m = try? JSONDecoder().decode(M.self, from: data) else { return GameInfo() }
        return GameInfo(game: m.game ?? "?", map: m.map ?? "?", engine: m.engine ?? "?")
    }
}
