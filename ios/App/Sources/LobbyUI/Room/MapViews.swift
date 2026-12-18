import BarLobby
import SwiftUI
import UIKit

/// Minimaps and thumbnails from the content server's /lobby/img/maps, kept in memory.
@MainActor
final class MapImages {
    static let shared = MapImages()
    private let cache = NSCache<NSURL, UIImage>()
    private var loading: [URL: Task<UIImage?, Never>] = [:]

    func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    /// A copy on disk, so the skirmish screen shows minimaps with no network
    /// (docs/offline.md): lobby-cache/img/<the URL's path>.
    private static func file(_ url: URL) -> URL {
        AppPaths.writeDir.appendingPathComponent("lobby-cache/img", isDirectory: true)
            .appendingPathComponent(url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    func load(_ url: URL) async -> UIImage? {
        if let i = cached(url) { return i }
        if let t = loading[url] { return await t.value }
        let disk = Self.file(url)
        let t = Task<UIImage?, Never> {
            if let data = try? Data(contentsOf: disk), let i = UIImage(data: data) { return i }
            guard let (data, r) = try? await URLSession.shared.data(from: url),
                  (r as? HTTPURLResponse)?.statusCode == 200, let i = UIImage(data: data) else { return nil }
            try? FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: disk, options: .atomic)
            return i
        }
        loading[url] = t
        let i = await t.value
        loading[url] = nil
        if let i { cache.setObject(i, forKey: url as NSURL) }
        return i
    }
}

/// A map's minimap at its real aspect, with start boxes drawn in team colours and
/// numbered, as Chobby's battle room draws them.
struct Minimap: View {
    var map: GameMap?
    var url: URL?
    var boxes: [Int: StartBox] = [:]
    var numbers = true
    @State private var image: UIImage?

    var body: some View {
        let aspect = map.map { CGFloat($0.images.width) / CGFloat(max($0.images.height, 1)) } ?? 1
        ZStack {
            if let image {
                Image(uiImage: image).resizable()
            } else {
                Color.black.opacity(0.5)
                if map == nil { Text("Map not on the server").barText(10, .regular, Bar.grey) }
            }
            GeometryReader { g in
                ForEach(boxes.keys.sorted(), id: \.self) { t in
                    let b = boxes[t]!
                    let r = CGRect(x: b.left * g.size.width, y: b.top * g.size.height,
                                   width: (b.right - b.left) * g.size.width, height: (b.bottom - b.top) * g.size.height)
                    ZStack {
                        Rectangle().fill(Bar.team(t).opacity(0.33))
                        Rectangle().strokeBorder(Bar.team(t), lineWidth: 1.2)
                        if numbers { Text("\(t + 1)").barText(min(18, r.height * 0.4), .heading) }
                    }
                    .frame(width: r.width, height: r.height)
                    .position(x: r.midX, y: r.midY)
                }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .overlay(Rectangle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1))
        .task(id: url) {
            guard let url else { return }
            image = MapImages.shared.cached(url)
            if image == nil { image = await MapImages.shared.load(url) }
        }
    }
}

extension GameMap {
    /// "12 x 8, up to 4".
    var sizeLine: String { "\(size.x) x \(size.z), up to \(maxPlayers)" }

    /// The name split into what the title shows and the version line ("Red Comet",
    /// "Remake 1.8 Mobile").
    var titleParts: (String, String) {
        let short = MapFilter.shortName(self)
        let rest = name.hasPrefix(short) ? String(name.dropFirst(short.count)).trimmingCharacters(in: .whitespaces) : ""
        return (short, rest)
    }
}
