import BarLobby
import Foundation

/// Which lobby the app is on. Only changes what the screens allow (lobby-design.md,
/// How it maps onto a backend): on both a player can claim an empty autohost room; on your
/// own server also with a password, and quick games.
enum LobbyServerMode: String, Sendable {
    case own, official

    /// Reads a stored or launch argument value. An unknown one reads as no choice, which
    /// an app with an own lobby takes as `.own`.
    init?(stored: String) {
        self.init(rawValue: stored)
    }

    var canCreateRooms: Bool { true }
    /// SPADS on BAR takes no room password from a client (hostSpadsRoom refuses one).
    var canSetRoomPassword: Bool { self == .own }
    /// BAR's autohost rooms keep their own titles: the sheet asks for no name.
    var canNameRooms: Bool { self == .own }
    var canQuickPlay: Bool { self == .own }
    /// The rooms list starts on "fits a phone" where most rooms would not.
    var defaultFitsPhone: Bool { self == .official }
    /// As the server choice and the rooms header name it.
    var serverName: String { self == .official ? "BAR official lobby" : "Own server" }
}

/// PvE game mode of a room, from the Lua AI in it.
enum RoomPvE: String, Sendable, Hashable {
    case raptors, scavengers
    init?(botShortName: String) {
        switch botShortName {
        case "RaptorsAI": self = .raptors
        case "ScavengersAI": self = .scavengers
        default: return nil
        }
    }
}

/// What a room row shows beyond the counts, from BattleSummary's room fields (on an own
/// lobby the room bot's list line, docs/lobby-protocol.md, Room list).
struct RoomExtras: Sendable, Hashable {
    var bossNames: [String] = []
    var ranked: Bool = false
    /// modoptions maxunits, per player.
    var unitCap: Int?
    var pve: RoomPvE?
    var botCount: Int = 0
    var startedAt: Date?
    var friendNames: [String] = []
    /// The room's options stop touch controls, as far as the phone knows (BattleSummary).
    var touchBlock: TouchBlock?

    init() {}

    init(_ s: BattleSummary, friendNames: [String]) {
        bossNames = s.bosses
        ranked = s.ranked
        unitCap = s.unitCap
        pve = s.pveAI.flatMap(RoomPvE.init(botShortName:))
        botCount = s.bots
        startedAt = s.startedAt
        touchBlock = s.touchBlock
        self.friendNames = friendNames
    }
}

/// One row of the rooms list.
struct Room: Identifiable, Sendable, Hashable {
    var summary: BattleSummary
    var extras: RoomExtras
    var id: BattleID { summary.id }

    var isFull: Bool { summary.playersKnown && summary.players >= summary.maxPlayers }
    /// The room's shape, for BAR's lobby where players are not known: "2 v 2", "4 FFA",
    /// "up to 6" (PvE rooms, or no team layout).
    var shape: String {
        let s = summary
        if extras.pve == nil, let size = s.teamSize, let n = s.teamCount, size > 0, n > 1 {
            if n == 2 { return "\(size) v \(size)" }
            if size == 1 { return "\(n) FFA" }
            if n <= 4 { return Array(repeating: String(size), count: n).joined(separator: " v ") }
            return "\(n) x \(size)"
        }
        return "up to \(s.maxPlayers)"
    }
    var kind: RoomKind {
        if extras.pve != nil { return .pve }
        return extras.botCount > 0 ? .ai : .pvp
    }
}

enum RoomKind: String, CaseIterable, Sendable { case pvp, ai, pve
    var label: String { switch self { case .pvp: "PvP"; case .ai: "vs AI"; case .pve: "PvE" } }
}

/// The filter chips on the Rooms tab (lobby-design.md, Rooms list), from Chobby's and
/// bar-lobby's lists.
struct RoomFilter: Sendable, Hashable {
    enum Size: Int, CaseIterable, Sendable {
        case oneVsOne = 2, twoVsTwo = 4, threeVsThree = 6, fourPlus = 8
        var label: String { switch self { case .oneVsOne: "1v1"; case .twoVsTwo: "2v2"; case .threeVsThree: "3v3"; case .fourPlus: "4v4+" } }
        func matches(_ maxPlayers: Int) -> Bool {
            self == .fourPlus ? maxPlayers >= 8 : maxPlayers == rawValue
        }
    }
    enum Ranked: CaseIterable, Sendable { case any, ranked, unranked
        var label: String { switch self { case .any: "Any"; case .ranked: "Ranked"; case .unranked: "Unranked" } }
    }

    var sizes: Set<Size> = []
    var map: String?
    var search = ""
    var ranked: Ranked = .any
    var kinds: Set<RoomKind> = []
    var hideLocked = false
    var hideRunning = false
    var friendsFirst = true
    /// Rooms with no pace warning that the phone can go into (`Pace.fitsPhone`).
    var fitsPhone = false

    var activeCount: Int {
        sizes.count + (map == nil ? 0 : 1) + (ranked == .any ? 0 : 1) + kinds.count
            + (hideLocked ? 1 : 0) + (hideRunning ? 1 : 0) + (fitsPhone ? 1 : 0)
    }

    /// `fits` is the "Fits a phone" rule, the same one as the row's warning (`Pace.fitsPhone`).
    func matches(_ r: Room, fits: (Room) -> Bool) -> Bool {
        let s = r.summary
        if !sizes.isEmpty, !sizes.contains(where: { $0.matches(s.maxPlayers) }) { return false }
        if let map, s.map != map { return false }
        if !search.isEmpty {
            let q = search.lowercased()
            let hay = ([s.title, s.map, s.founderName] + r.extras.bossNames).joined(separator: " ").lowercased()
            if !hay.contains(q) { return false }
        }
        switch ranked {
        case .any: break
        case .ranked: if !r.extras.ranked { return false }
        case .unranked: if r.extras.ranked { return false }
        }
        if !kinds.isEmpty, !kinds.contains(r.kind) { return false }
        if hideLocked, s.locked || s.passworded { return false }
        if hideRunning, s.inGame { return false }
        if fitsPhone, !fits(r) { return false }
        return true
    }

    /// Friends' rooms first, then open before running, then fuller rooms first.
    func sorted(_ rooms: [Room]) -> [Room] {
        rooms.sorted { a, b in
            let fa = !a.extras.friendNames.isEmpty, fb = !b.extras.friendNames.isEmpty
            if friendsFirst, fa != fb { return fa }
            if a.summary.inGame != b.summary.inGame { return !a.summary.inGame }
            if a.summary.players != b.summary.players { return a.summary.players > b.summary.players }
            return a.id < b.id
        }
    }
}

/// How a tap on a room joins it: as a player when a slot is free, else as a spectator
/// (one step, where Chobby takes two). Running games are watched.
enum JoinAs: Sendable, Equatable { case player, spectator }

extension Room {
    var joinAs: JoinAs { summary.inGame || isFull ? .spectator : .player }
    var actionLabel: String { summary.inGame ? "Watch" : (isFull ? "Spectate" : "Join") }
}
