import BarContent
import Foundation

let usage = """
usage: bar-official-fetch --dest DIR [--game NAME] [--map NAME] [--also DIR] [--plan] [--jobs N]

Fetches a BAR room's exact game (rapid) and map from BAR's own mirrors into DIR, laid
out as the engine reads a data dir. Ctrl-C stops; the next run resumes.

  --game NAME  game as the room names it, e.g. "Beyond All Reason test-32368-452d1d6"
  --map NAME   map as the room names it, e.g. "Red Comet Remake 1.8"
  --also DIR   another data dir whose pool files are linked, not fetched (repeatable)
  --plan       only look up: the game's package and pool plan, the map's mirror entry
  --jobs N     files at once (default 12)
"""

var dest: URL?
var game: String?
var map: String?
var also: [URL] = []
var planOnly = false
var jobs = 12

func err(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
func dir(_ s: String) -> URL { URL(fileURLWithPath: (s as NSString).expandingTildeInPath, isDirectory: true) }

var args = CommandLine.arguments.dropFirst()
func value(_ flag: String) -> String {
    guard let v = args.popFirst() else { err("\(flag) needs a value\n\(usage)"); exit(2) }
    return v
}
while let a = args.popFirst() {
    switch a {
    case "--dest": dest = dir(value(a))
    case "--game": game = value(a)
    case "--map": map = value(a)
    case "--also": also.append(dir(value(a)))
    case "--plan": planOnly = true
    case "--jobs": jobs = Int(value(a)) ?? jobs
    case "-h", "--help": print(usage); exit(0)
    default: err("unknown argument \(a)\n\(usage)"); exit(2)
    }
}
guard let dest, game != nil || map != nil else { err(usage); exit(2) }

@Sendable func mb(_ b: Int64) -> String { String(format: "%.1f MB", Double(b) / 1_000_000) }

var cfg = OfficialConfiguration(dataDirectory: dest, otherDataDirectories: also)
cfg.concurrency = jobs
let content = OfficialContent(configuration: cfg)
let lastLine = LockedTime()

let work = Task {
    if planOnly {
        if let game {
            let p = try await content.plan(game: game)
            print("game \(game): package \(p.version.hash) (tag \(p.version.tag)), \(p.entries) entries, "
                  + "\(p.pool.present.count + p.pool.link.count + p.pool.fetch.count) pool files: "
                  + "\(p.pool.present.count) present, \(p.pool.link.count) to link, \(p.pool.fetch.count) to fetch, "
                  + "\(mb(p.pool.fetchRawBytes)) uncompressed, about \(mb(p.pool.estimatedBytes)) to download")
        }
        if let map {
            let m = try await content.find(map: map)
            print("map \(map): \(m.filename), \(mb(m.size)), md5 \(m.md5), \(m.mirrors.first ?? "")")
        }
        return
    }
    let r = try await content.ensure(game: game, map: map) { p in
        guard lastLine.due(every: 2) || p.phase == .done else { return }
        err("\(p.phase.rawValue): \(p.filesDone)/\(p.filesTotal) files, \(mb(p.bytesDone)) of \(mb(p.bytesTotal))"
            + (p.filesFailed > 0 ? ", \(p.filesFailed) failed" : ""))
    }
    print(String(format: "done in %.1f s: game %@ (%d present, %d linked, %d fetched, %@), map %@ (%@)",
                 r.seconds, r.gameHash ?? "already there", r.poolPresent, r.poolLinked, r.poolFetched,
                 mb(r.poolBytes), r.mapFile ?? "already there", mb(r.mapBytes)))
}

signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler {
    err("stopping; the next run resumes")
    work.cancel()
}
sigint.resume()

do {
    try await work.value
    exit(0)
} catch is CancellationError {
    err("cancelled")
    exit(130)
} catch {
    err("failed: \(error)")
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
