// SPDX-License-Identifier: GPL-2.0-or-later
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// BAR's lobby art fetched on first launch, for a build that carries none of it
/// (BAR_ART_AT_RUNTIME, docs/lobby.md). The build's art manifest (scripts/art-manifest.py)
/// names each file's source, the hash it must have and how it is processed; this fetches,
/// checks and processes each one as scripts/lobby-assets.py does at build time, into a
/// directory of its own per manifest.
public enum LobbyArt {
    /// What is done to a fetched file (lobby-assets.py: copy, width, magick, portrait).
    public enum Op: Equatable, Sendable {
        case copy
        /// Scaled down to this width when wider; PNG or JPEG (quality 85) by the extension.
        case width(Int)
        /// A JPEG scaled down to fit this width (and four times it in height), quality 85.
        case jpegWidth(Int)
        /// A full height strip 0.56 of the height wide, centred at this fraction of the
        /// width, as a JPEG at quality 80.
        case portrait(Double)

        init?(_ s: String) {
            let p = s.split(separator: ":", maxSplits: 1).map(String.init)
            switch (p.first, p.count == 2 ? p[1] : nil) {
            case ("copy", nil): self = .copy
            case ("width", let v?): guard let w = Int(v), w > 0 else { return nil }; self = .width(w)
            case ("jpeg-width", let v?): guard let w = Int(v), w > 0 else { return nil }; self = .jpegWidth(w)
            case ("portrait", let v?): guard let c = Double(v), (0...1).contains(c) else { return nil }; self = .portrait(c)
            default: return nil
            }
        }
    }

    public enum Hash: Equatable, Sendable {
        /// MD5 of the contents (a rapid pool file, gzipped, is named by it).
        case md5(String)
        case sha256(String)
    }

    public struct Item: Equatable, Sendable {
        public var path: String
        public var url: URL
        public var hash: Hash
        public var op: Op
        /// A rapid pool file: gzip of the contents.
        public var gzipped: Bool { url.path.hasSuffix(".gz") }
    }

    public struct Manifest: Sendable {
        public var items: [Item]
        /// SHA-256 of the manifest's text: which art this is. A new pin is a new directory.
        public var id: String
    }

    public enum ArtError: Error, CustomStringConvertible, Equatable {
        case badManifest(line: Int)
        case badPath(String)
        case hashMismatch(path: String)
        case undecodable(path: String)
        /// Files that failed, the first one's path, and why in a few words.
        case failed(count: Int, first: String, reason: String)

        public var description: String {
            switch self {
            case .badManifest(let l): return "art manifest line \(l) is not valid"
            case .badPath(let p): return "art manifest path \(p) leaves the art directory"
            case .hashMismatch(let p): return "\(p) does not match its hash"
            case .undecodable(let p): return "\(p) is not an image this phone can read"
            case .failed(let n, let first, let why): return "\(n) file\(n == 1 ? "" : "s") failed, first \(first): \(why)"
            }
        }
    }

    /// Why a fetch failed, in a few words.
    public static func reason(_ error: Error) -> String {
        if let e = error as? URLError {
            switch e.code {
            case .notConnectedToInternet: return "no network"
            case .timedOut: return "no answer"
            case .cannotFindHost, .dnsLookupFailed: return "name not found"
            case .cannotConnectToHost: return "connection refused"
            // Without its closing full stop: callers put the reason inside a sentence.
            default:
                let text = e.localizedDescription
                return text.hasSuffix(".") ? String(text.dropLast()) : text
            }
        }
        if let e = error as? ArtError, case .failed(_, _, let why) = e { return why }
        return String(describing: error)
    }

    /// Reads the manifest: `# ...` comments, then `path<TAB>url<TAB>md5:|sha256:hex<TAB>op`.
    public static func parse(_ text: String) throws -> Manifest {
        var items: [Item] = []
        for (n, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if line.isEmpty || line.hasPrefix("#") { continue }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4, let url = URL(string: f[1]), url.scheme == "https" || url.scheme == "http",
                  let op = Op(f[3]) else { throw ArtError.badManifest(line: n + 1) }
            let hash: Hash
            if f[2].hasPrefix("md5:"), Rapid.isMD5(String(f[2].dropFirst(4))) {
                hash = .md5(f[2].dropFirst(4).lowercased())
            } else if f[2].hasPrefix("sha256:"), f[2].count == 71 {
                hash = .sha256(f[2].dropFirst(7).lowercased())
            } else {
                throw ArtError.badManifest(line: n + 1)
            }
            let parts = f[0].split(separator: "/")
            guard !f[0].hasPrefix("/"), !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else {
                throw ArtError.badPath(f[0])
            }
            items.append(Item(path: f[0], url: url, hash: hash, op: op))
        }
        return Manifest(items: items, id: SHA256File.hex(SHA256.hash(data: Data(text.utf8))))
    }

    /// The file's contents once fetched: the gzip opened and the hash checked.
    public static func verified(_ data: Data, for item: Item) throws -> Data {
        let contents = item.gzipped ? try Gzip.decompress(data) : data
        let got: String
        switch item.hash {
        case .md5: got = SHA256File.hex(Insecure.MD5.hash(data: contents))
        case .sha256: got = SHA256File.hex(SHA256.hash(data: contents))
        }
        switch item.hash {
        case .md5(let h), .sha256(let h):
            guard got == h else { throw ArtError.hashMismatch(path: item.path) }
        }
        return contents
    }

    /// The app's copy of a checked file, as lobby-assets.py makes it.
    public static func process(_ data: Data, op: Op, path: String) throws -> Data {
        if op == .copy { return data }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw ArtError.undecodable(path: path) }
        let jpeg = path.hasSuffix(".jpg")
        switch op {
        case .copy:
            return data
        case .width(let w):
            guard image.width > w else { return data }
            return try encode(scaled(image, width: w), jpeg: jpeg, quality: 0.85, path: path)
        case .jpegWidth(let w):
            let f = min(Double(w) / Double(image.width), Double(w * 4) / Double(image.height))
            let out = f < 1 ? try scaled(image, width: max(1, Int((Double(image.width) * f).rounded()))) : image
            return try encode(out, jpeg: true, quality: 0.85, path: path)
        case .portrait(let cx):
            let h = image.height
            let cw = Int(Double(h) * 0.56)
            let x0 = Int(max(0, min(Double(image.width - cw), Double(image.width) * cx - Double(cw) / 2)))
            guard let strip = image.cropping(to: CGRect(x: x0, y: 0, width: min(cw, image.width), height: h)) else {
                throw ArtError.undecodable(path: path)
            }
            return try encode(strip, jpeg: true, quality: 0.80, path: path)
        }
    }

    static func scaled(_ image: CGImage, width w: Int) throws -> CGImage {
        let h = max(1, Int((Double(image.height) * Double(w) / Double(image.width)).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ArtError.undecodable(path: "scaling")
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage() else { throw ArtError.undecodable(path: "scaling") }
        return out
    }

    static func encode(_ image: CGImage, jpeg: Bool, quality: Double, path: String) throws -> Data {
        let out = NSMutableData()
        let type = (jpeg ? UTType.jpeg : UTType.png).identifier as CFString
        guard let dest = CGImageDestinationCreateWithData(out, type, 1, nil) else { throw ArtError.undecodable(path: path) }
        let props: [CFString: Any] = jpeg ? [kCGImageDestinationLossyCompressionQuality: quality] : [:]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw ArtError.undecodable(path: path) }
        return out as Data
    }

    /// Progress: files made out of all, and bytes fetched.
    public struct Progress: Sendable, Equatable {
        public var done: Int
        public var total: Int
        public var bytes: Int64
        public var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }
    }

    /// Fetches a manifest's art into `root/<id prefix>/`. A `.complete` file written last
    /// says every file is in; a directory for another manifest is removed once this one
    /// is complete.
    public final class Store: @unchecked Sendable {
        public let manifest: Manifest
        public let root: URL
        /// Replaces the scheme, host and port of every source (a test source).
        public var source: URL?
        public var concurrency = 6
        public var retries = 2
        private let session: URLSession

        public init(manifest: Manifest, root: URL, session: URLSessionConfiguration = .default) {
            self.manifest = manifest
            self.root = root
            let s = session.copy() as! URLSessionConfiguration
            s.timeoutIntervalForRequest = 20
            s.timeoutIntervalForResource = 120
            s.waitsForConnectivity = false
            self.session = URLSession(configuration: s)
        }

        deinit { session.finishTasksAndInvalidate() }

        public var directory: URL { root.appendingPathComponent(String(manifest.id.prefix(16)), isDirectory: true) }
        private var marker: URL { directory.appendingPathComponent(".complete") }

        public var isComplete: Bool {
            (try? String(contentsOf: marker, encoding: .utf8)) == manifest.id
        }

        func sourceURL(_ u: URL) -> URL {
            guard let s = source, var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
            c.scheme = s.scheme
            c.host = s.host
            c.port = s.port
            return c.url ?? u
        }

        /// Every file not already there, then the marker. Throws when any file failed;
        /// the ones made are kept, so a retry fetches only the rest.
        public func fetch(progress: (@Sendable (Progress) -> Void)? = nil) async throws {
            if isComplete { return }
            let fm = FileManager.default
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            var todo: [Item] = []
            var done = 0
            for i in manifest.items {
                if fm.fileExists(atPath: directory.appendingPathComponent(i.path).path) { done += 1 } else { todo.append(i) }
            }
            let total = manifest.items.count
            var bytes: Int64 = 0
            progress?(Progress(done: done, total: total, bytes: 0))
            var failures: [(String, Error)] = []
            try await withThrowingTaskGroup(of: (Int64, (String, Error)?).self) { group in
                var it = todo.makeIterator()
                func next() -> Bool {
                    guard let item = it.next() else { return false }
                    group.addTask {
                        do {
                            return (try await self.make(item), nil)
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            if Task.isCancelled { throw CancellationError() }
                            return (0, (item.path, error))
                        }
                    }
                    return true
                }
                for _ in 0..<max(concurrency, 1) where next() {}
                while let (n, failure) = try await group.next() {
                    if let failure { failures.append(failure) } else { done += 1; bytes += n }
                    progress?(Progress(done: done, total: total, bytes: bytes))
                    _ = next()
                }
            }
            if let (path, error) = failures.first {
                throw ArtError.failed(count: failures.count, first: path, reason: LobbyArt.reason(error))
            }
            try manifest.id.write(to: marker, atomically: true, encoding: .utf8)
            // Art for an older manifest goes once this one is in.
            for d in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            where d.lastPathComponent != directory.lastPathComponent {
                try? fm.removeItem(at: d)
            }
        }

        /// One file: fetched, checked, processed, then renamed into place. Returns the
        /// bytes fetched.
        private func make(_ item: Item) async throws -> Int64 {
            var last: Error = URLError(.unknown)
            for attempt in 0...max(retries, 0) {
                try Task.checkCancellation()
                if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt) * 500_000_000) }
                do {
                    let (data, resp) = try await session.data(from: sourceURL(item.url))
                    let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                    guard status == 200 else {
                        throw DownloadError.httpStatus(path: item.path, status: status)
                    }
                    let out = try LobbyArt.process(try LobbyArt.verified(data, for: item), op: item.op, path: item.path)
                    let dest = directory.appendingPathComponent(item.path)
                    try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(),
                                                            withIntermediateDirectories: true)
                    let part = dest.appendingPathExtension("part")
                    try out.write(to: part)
                    _ = try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.moveItem(at: part, to: dest)
                    return Int64(data.count)
                } catch let e as URLError where [.cannotFindHost, .dnsLookupFailed, .notConnectedToInternet].contains(e.code) {
                    throw e   // no network or no such host: retrying now will not help
                } catch let e as ArtError {
                    throw e
                } catch {
                    last = error
                }
            }
            throw last
        }
    }
}
