import BarContent
import Foundation

let usage = """
usage: bar-content-sync --url URL [--dest DIR] [--jobs N] [--quiet]

Syncs the BAR content server's manifest into DIR. A second run with nothing new is a
no-op. Ctrl-C stops; the next run resumes partial files.

  --url URL   manifest URL (required)
  --dest DIR  content directory (default ~/Library/Application Support/bar/content)
  --jobs N    files at once (default 12)
  --quiet     no progress lines, only the summary
"""

var manifestURL: URL?
var dest: URL?
var jobs = 12
var quiet = false

var args = CommandLine.arguments.dropFirst()
func value(_ flag: String) -> String {
    guard let v = args.popFirst() else {
        FileHandle.standardError.write(Data("\(flag) needs a value\n\(usage)\n".utf8))
        exit(2)
    }
    return v
}
while let a = args.popFirst() {
    switch a {
    case "--url": manifestURL = URL(string: value(a)) ?? manifestURL
    case "--dest": dest = URL(fileURLWithPath: (value(a) as NSString).expandingTildeInPath, isDirectory: true)
    case "--jobs": jobs = Int(value(a)) ?? jobs
    case "--quiet": quiet = true
    case "-h", "--help": print(usage); exit(0)
    default:
        FileHandle.standardError.write(Data("unknown argument \(a)\n\(usage)\n".utf8))
        exit(2)
    }
}

func mb(_ b: Int64) -> String { String(format: "%.1f MB", Double(b) / 1_000_000) }
func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

let contentDir: URL
do {
    contentDir = try dest ?? SyncConfiguration.defaultContentDirectory()
} catch {
    err("no content directory: \(error)")
    exit(1)
}

guard let manifestURL else {
    err("no manifest URL: give --url (your content server's manifest.json)")
    exit(2)
}
var cfg = SyncConfiguration(manifestURL: manifestURL, contentDirectory: contentDir)
cfg.concurrency = jobs
let syncer = ContentSync(configuration: cfg)

let started = Date()
let showProgress = !quiet
let lastLine = LockedTime()
let work = Task {
    try await syncer.sync { p in
        guard showProgress, lastLine.due(every: 2) || p.phase == .done else { return }
        let rate = Double(p.bytesDone) / max(Date().timeIntervalSince(started), 0.001) / 1_000_000
        err("\(p.phase.rawValue): \(p.filesDone)/\(p.filesTotal) files, \(mb(p.bytesDone)) of \(mb(p.bytesTotal))"
            + (p.phase == .downloading ? String(format: ", %.1f MB/s", rate) : "")
            + (p.filesFailed > 0 ? ", \(p.filesFailed) failed" : ""))
    }
}

signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    err("stopping; the next run resumes")
    work.cancel()
}
sigint.resume()

do {
    let r = try await work.value
    let gb = Double(r.totalBytes) / 1_000_000_000
    if r.upToDate {
        print(String(format: "up to date: %d files, %.2f GB, manifest %@, %.1f s",
                     r.totalFiles, gb, String(r.manifestID.prefix(12)), r.seconds))
    } else {
        print(String(format: "synced: %d files, %.2f GB, manifest %@, %.1f s; downloaded %d (%@), verified %d, kept %d, deleted %d",
                     r.totalFiles, gb, String(r.manifestID.prefix(12)), r.seconds,
                     r.downloadedFiles, mb(r.downloadedBytes), r.verifiedFiles, r.keptFiles, r.deletedFiles))
    }
    exit(0)
} catch is CancellationError {
    err("cancelled")
    exit(130)
} catch {
    err("sync failed: \(error)")
    exit(1)
}

final class LockedTime: @unchecked Sendable {
    private let lock = NSLock()
    private var last: TimeInterval = 0
    func due(every s: TimeInterval) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        if now - last >= s { last = now; return true }
        return false
    }
}
