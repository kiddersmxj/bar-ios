import Foundation

// The lobby data bar-lobby-data writes on the game host and bar-content serves under
// /lobby/ (docs/content.md, Lobby data). Field names follow the JSON.

/// A JSON scalar: modoption defaults are strings, numbers, bools or absent.
public enum JSONValue: Codable, Hashable, Sendable, CustomStringConvertible {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else { self = .null }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        }
    }

    /// As the start script writes it: bools as 1 or 0, whole numbers without ".0".
    public var scriptValue: String {
        switch self {
        case .string(let s): return s
        case .bool(let b): return b ? "1" : "0"
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int64(n)) : String(n)
        case .null: return ""
        }
    }

    public var description: String { scriptValue }
}

public struct LobbyIndex: Codable, Sendable {
    public struct File: Codable, Sendable { public var path: String; public var size: Int; public var sha256: String }
    public var format: Int
    public var id: String
    public var generated: String
    public var game: String
    public var engine: String
    public var documents: [String: String]
    public var files: [File]
}

public struct GameMap: Codable, Sendable, Identifiable, Hashable {
    public struct Size: Codable, Sendable, Hashable { public var x: Int; public var z: Int }
    public struct StartPosition: Codable, Sendable, Hashable {
        public var team: Int; public var x: Double; public var z: Double
        /// Position as a fraction of the map's width and height.
        public var fx: Double; public var fz: Double
    }
    /// A start box as fractions of the map, 0 at the top left.
    public struct StartBox: Codable, Sendable, Hashable {
        public var allyTeam: Int
        public var left: Double; public var top: Double; public var right: Double; public var bottom: Double
    }
    public struct Range: Codable, Sendable, Hashable { public var min: Double?; public var max: Double? }
    public struct Images: Codable, Sendable, Hashable {
        public var minimap: String; public var thumb: String
        public var width: Int; public var height: Int; public var thumbWidth: Int; public var thumbHeight: Int
    }

    /// The name the start script's MapName wants.
    public var name: String
    public var archive: String
    /// A BAR Mobile copy: the maps the phones play.
    public var mobile: Bool
    public var hostMap: Bool
    public var description: String
    public var author: String
    /// BAR's size label, e.g. 12x8.
    public var size: Size
    public var elmos: Size
    public var startPositions: [StartPosition]
    public var maxPlayers: Int
    public var startBoxes: [StartBox]?
    public var height: Range
    public var wind: Range
    public var tidal: Double?
    public var maxMetal: Double?
    public var extractorRadius: Double?
    public var images: Images

    public var id: String { name }
    public var sizeLabel: String { "\(size.x)x\(size.z)" }
}

public struct MapList: Codable, Sendable {
    public var hostMap: String
    public var maps: [GameMap]
}

public struct ModOptionSection: Codable, Sendable, Identifiable, Hashable {
    public var key: String
    public var name: String?
    public var desc: String?
    public var weight: Double?
    public var hidden: Bool
    public var experimental: Bool
    public var id: String { key }
}

public struct ModOption: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case bool, number, list, string, subheader, separator, link
        case unknown
        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }
    public struct Item: Codable, Sendable, Hashable {
        public var key: String
        public var name: String?
        public var desc: String?
        /// Options to hide (lock) or show (unlock) while this item is chosen.
        public var lock: [String]?
        public var unlock: [String]?
    }

    public var key: String
    public var name: String?
    public var desc: String?
    public var type: Kind
    public var section: String?
    public var def: JSONValue?
    public var min: Double?
    public var max: Double?
    public var step: Double?
    public var maxlen: Int?
    public var hint: String?
    public var items: [Item]?
    public var lock: [String]?
    public var unlock: [String]?
    public var bitmask: Int?
    public var column: Double?
    public var link: String?
    public var hidden: Bool
    public var experimental: Bool
    /// Not hidden and not in a hidden section: what BAR's own lobby shows.
    public var visible: Bool

    /// A value the player can set (not layout).
    public var isSetting: Bool { [.bool, .number, .list, .string].contains(type) }
}

public struct ModOptions: Codable, Sendable {
    public var game: String
    public var sections: [ModOptionSection]
    /// In the order modoptions.lua lists them, layout entries included.
    public var options: [ModOption]

    public func option(_ key: String) -> ModOption? { options.first { $0.key == key && $0.isSetting } }

    /// Visible settings of one section, layout entries kept in place for the screen.
    public func visible(in section: String) -> [ModOption] {
        options.filter { $0.section == section && $0.visible }
    }

    /// Every setting's default, as the start script writes it.
    public var defaults: [String: String] {
        var out: [String: String] = [:]
        for o in options where o.isSetting { if let d = o.def, d != .null { out[o.key] = d.scriptValue } }
        return out
    }
}

public struct AIList: Codable, Sendable {
    public struct Profile: Codable, Sendable, Hashable { public var key: String; public var name: String }
    public struct Option: Codable, Sendable, Hashable {
        public var key: String; public var name: String?; public var desc: String?
        public var type: String; public var section: String?; public var def: JSONValue?
    }
    public struct Skirmish: Codable, Sendable, Hashable {
        public var shortName: String
        public var version: String
        public var name: String
        /// "host": run by the host's aihost spectator, not on a phone.
        public var runsOn: String
        public var profiles: [Profile]
        public var defaultProfile: String?
        public var options: [Option]
    }
    public struct ModOptionDefault: Codable, Sendable, Hashable { public var key: String; public var def: JSONValue? }
    public struct LuaAI: Codable, Sendable, Hashable {
        /// The start script's ShortName.
        public var name: String
        public var desc: String
        public var title: String
        /// "game": the game code runs it on every client.
        public var runsOn: String
        /// Must be alone on its ally team (Raptors, Scavengers).
        public var ownAllyTeam: Bool?
        public var modoptionsSection: String?
        public var modoptions: [ModOptionDefault]?
        public var icon: String?
    }
    public var game: String
    public var engine: String
    public var skirmish: [Skirmish]
    public var lua: [LuaAI]
}

public struct Faction: Codable, Sendable, Hashable, Identifiable {
    /// The start script's Side.
    public var side: String
    public var key: String
    public var startUnit: String
    public var unitName: String?
    public var tagline: String?
    /// Modoptions the faction needs set (Legion: experimentallegionfaction=1).
    public var needsModoptions: [String: String]
    public var icon: String?
    public var unitPic: String?
    public var id: String { key }
}

public struct FactionList: Codable, Sendable {
    public var game: String
    public var factions: [Faction]
}

/// Everything the lobby screens need about the game, from one index id.
public struct GameData: Sendable {
    public var index: LobbyIndex
    public var maps: MapList
    public var modOptions: ModOptions
    public var ais: AIList
    public var factions: FactionList
    /// The server's /lobby/ URL: image paths in the documents are relative to it.
    public var base: URL

    public func url(_ path: String) -> URL { base.appendingPathComponent(path) }
    /// Maps the phones can play.
    public var playableMaps: [GameMap] { maps.maps.filter(\.mobile) }
}

/// Fetches the lobby data, keeps the last good copy on disk, and serves it from there
/// when the server cannot be reached.
public final class GameDataClient: @unchecked Sendable {
    public let base: URL
    private let cacheDir: URL?
    private let session: URLSession

    /// `base`: e.g. https://content.example.invalid/lobby/. `cacheDir`: where the last
    /// good copy is kept (nil for none).
    public init(base: URL, cacheDir: URL?, session: URLSession = .shared) {
        self.base = base
        self.cacheDir = cacheDir
        self.session = session
    }

    public enum Failure: Error, CustomStringConvertible {
        case http(String, Int)
        case noCopy(Error)
        public var description: String {
            switch self {
            case .http(let p, let c): return "lobby data: \(p) answered \(c)"
            case .noCopy(let e): return "lobby data: server unreachable and no saved copy (\(e))"
            }
        }
    }

    /// The current data: from the server when it answers (refreshing the saved copy if
    /// the index id changed), otherwise the saved copy.
    public func load() async throws -> GameData {
        do {
            let indexData = try await fetch("index.json")
            let index = try JSONDecoder().decode(LobbyIndex.self, from: indexData)
            if let cached = try? loadCached(), cached.index.id == index.id { return cached }
            var docs: [String: Data] = ["index.json": indexData]
            for name in ["maps", "modoptions", "ais", "factions"] {
                let path = index.documents[name] ?? "\(name).json"
                docs[name] = try await fetch(path)
            }
            let data = try decode(docs)
            save(docs)
            return data
        } catch {
            if let cached = try? loadCached() { return cached }
            throw Failure.noCopy(error)
        }
    }

    /// Bytes of an image (or any file) named in the data.
    public func file(_ path: String) async throws -> Data { try await fetch(path) }

    private func fetch(_ path: String) async throws -> Data {
        let (data, response) = try await session.data(from: base.appendingPathComponent(path))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.http(path, code) }
        return data
    }

    func decode(_ docs: [String: Data]) throws -> GameData {
        let d = JSONDecoder()
        return GameData(
            index: try d.decode(LobbyIndex.self, from: docs["index.json"] ?? Data()),
            maps: try d.decode(MapList.self, from: docs["maps"] ?? Data()),
            modOptions: try d.decode(ModOptions.self, from: docs["modoptions"] ?? Data()),
            ais: try d.decode(AIList.self, from: docs["ais"] ?? Data()),
            factions: try d.decode(FactionList.self, from: docs["factions"] ?? Data()),
            base: base)
    }

    private func loadCached() throws -> GameData {
        guard let dir = cacheDir else { throw CocoaError(.fileNoSuchFile) }
        var docs: [String: Data] = [:]
        for name in ["index.json", "maps", "modoptions", "ais", "factions"] {
            docs[name] = try Data(contentsOf: dir.appendingPathComponent(name.hasSuffix(".json") ? name : name + ".json"))
        }
        return try decode(docs)
    }

    private func save(_ docs: [String: Data]) {
        guard let dir = cacheDir else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // The index last, so a half-written copy never matches an id.
        for (name, data) in docs where name != "index.json" {
            try? data.write(to: dir.appendingPathComponent(name + ".json"), options: .atomic)
        }
        if let index = docs["index.json"] {
            try? index.write(to: dir.appendingPathComponent("index.json"), options: .atomic)
        }
    }
}
