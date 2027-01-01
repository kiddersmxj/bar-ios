import BarContent
import Foundation

// The phone's texture converter on a Mac, on the same code the app runs
// (docs/graphics.md, Textures converted on the phone):
//   bar-astc --write DIR [--also DIR]... [--threads N] [--plan] [game|maps|all]
// DIR is an engine data dir (packages/, pool/, rapid/, maps/); overlays go to
// DIR/games/ as the app writes them. --also adds read-only data dirs.

var write: URL?
var also: [URL] = []
var threads = 4
var what = "all"
var planOnly = false
var args = CommandLine.arguments.dropFirst()
while let a = args.popFirst() {
    switch a {
    case "--write": write = args.popFirst().map { URL(fileURLWithPath: $0, isDirectory: true) }
    case "--also": if let d = args.popFirst() { also.append(URL(fileURLWithPath: d, isDirectory: true)) }
    case "--threads": threads = args.popFirst().flatMap(Int.init) ?? threads
    case "--plan": planOnly = true
    case "game", "maps", "all": what = a
    default:
        FileHandle.standardError.write(Data("usage: bar-astc --write DIR [--also DIR]... [--threads N] [--plan] [game|maps|all]\n".utf8))
        exit(2)
    }
}
guard let write else {
    FileHandle.standardError.write(Data("bar-astc: --write DIR is required\n".utf8))
    exit(2)
}

var c = AstcConfiguration(writeDirectory: write, otherDataDirectories: also)
c.threads = threads
let astc = AstcOverlays(configuration: c)
for f in astc.removeShadowed() { print("removed \(f): another data dir has it") }
let jobs = astc.pendingJobs().filter {
    switch ($0, what) {
    case (.game, "maps"), (.map, "game"): return false
    default: return true
    }
}
print("\(jobs.count) jobs: \(jobs.map(\.description).joined(separator: ", "))")
if planOnly { exit(0) }
var failed = false
for job in jobs {
    var last = Date.distantPast
    do {
        let r = try astc.run(job, progress: { p in
            if Date().timeIntervalSince(last) > 5 || p.done == p.total {
                last = Date()
                print("  \(p.job): \(p.done) of \(p.total)")
            }
        })
        print(String(format: "%@: %@, %d converted, %d reused, %d skipped, %.1f s%@", job.description, r.overlayName,
                     r.converted, r.reused, r.skipped, r.seconds, r.overlay.map { ", \($0.path)" } ?? ""))
    } catch {
        print("\(job.description): failed: \(error)")
        failed = true
    }
}
exit(failed ? 1 : 0)
