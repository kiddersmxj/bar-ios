import BarLobby
import Foundation

// The room's rules, apart from any view: who sits in which team block, what a drag
// does, which bots may be added and with what status, the speed line, the start boxes
// for a team count. Screens in this folder draw from these (docs/lobby-design.md, Room
// and Game setup).

/// A row in a team block or the spectator list.
enum RoomMember: Identifiable, Hashable {
    case user(BattleUser)
    case bot(BattleBot)

    var id: String {
        switch self {
        case .user(let u): return "u:" + u.id
        case .bot(let b): return "b:" + b.name
        }
    }
    var name: String {
        switch self {
        case .user(let u): return u.user.name
        case .bot(let b): return b.name
        }
    }
    var status: BattleStatus {
        switch self {
        case .user(let u): return u.status
        case .bot(let b): return b.status
        }
    }
    var colour: TeamColour {
        switch self {
        case .user(let u): return u.colour
        case .bot(let b): return b.colour
        }
    }
    var bot: BattleBot? { if case .bot(let b) = self { return b }; return nil }
    var user: BattleUser? { if case .user(let u) = self { return u }; return nil }
}

/// One ally team as the room shows it.
struct TeamBlock: Identifiable, Hashable {
    var allyTeam: Int
    var members: [RoomMember]
    /// Seats for players and bots; free ones show as empty rows.
    var slots: Int
    /// Raptors or Scavengers: the block is theirs alone, no seats, no Add bot.
    var pve: String?
    var id: Int { allyTeam }
    var freeSlots: Int { pve == nil ? max(0, slots - members.count) : 0 }
}

enum RoomRules {
    /// How a vote ended, from the room's line: our room bot's "Vote passed: ..." or
    /// SPADS's "Vote for command "..." passed." (also "failed (delay expired)"); nil for
    /// any other line.
    static func voteEnd(_ text: String) -> Bool? {
        if text.hasPrefix("Vote passed") { return true }
        if text.hasPrefix("Vote failed") { return false }
        guard text.hasPrefix("Vote for command \"") else { return nil }
        if text.hasSuffix("\" passed.") || text.contains("\" passed (") { return true }
        if text.hasSuffix("\" failed.") || text.contains("\" failed (") { return false }
        return nil
    }

    /// The vote panel's title: START and FORCE START as before; SPADS's other commands
    /// in short ("set map X" is MAP X, "bKick bob" is KICK BOB).
    static func voteTitle(_ command: String) -> String {
        switch command {
        case "start": return "VOTE: START"
        case "forcestart": return "VOTE: FORCE START"
        default:
            var c = command
            for (long, short) in [("set map ", "map "), ("bKick ", "kick "), ("bSet ", "set "), ("bset ", "set ")]
            where c.hasPrefix(long) { c = short + c.dropFirst(long.count) }
            return "VOTE: " + c.uppercased()
        }
    }
    /// The Lua AIs BAR puts on an ally team of their own (ais.json `ownAllyTeam`).
    static let pveShortNames: Set<String> = ["RaptorsAI", "ScavengersAI"]

    static func isPvE(_ bot: BattleBot) -> Bool { pveShortNames.contains(bot.shortName) }

    /// How many human ally teams the room has: the team builder's choice, else what the
    /// players, bots and start boxes use, at least two.
    static func teamCount(_ b: Battle, chosen: Int?) -> Int {
        if let chosen { return chosen }
        let pveTeams = Set(b.bots.filter(isPvE).map(\.status.allyTeam))
        let used = (b.players.map(\.status.allyTeam) + b.bots.filter { !isPvE($0) }.map(\.status.allyTeam))
            .filter { !pveTeams.contains($0) }
        let boxes = b.startBoxes.keys.filter { !pveTeams.contains($0) }
        return max(2, (used.max() ?? 0) + 1, boxes.count)
    }

    /// Team blocks in ally team order, PvE blocks last, then the spectators.
    static func layout(_ b: Battle, teams chosenTeams: Int?, slotsPerTeam: Int?) -> (teams: [TeamBlock], spectators: [BattleUser]) {
        let count = teamCount(b, chosen: chosenTeams)
        let slots = slotsPerTeam ?? max(1, Int((Double(b.maxPlayers) / Double(count)).rounded(.up)))
        var blocks: [Int: TeamBlock] = [:]
        for t in 0..<count { blocks[t] = TeamBlock(allyTeam: t, members: [], slots: slots, pve: nil) }
        for u in b.players.sorted(by: { $0.status.team < $1.status.team }) {
            blocks[u.status.allyTeam, default: TeamBlock(allyTeam: u.status.allyTeam, members: [], slots: slots, pve: nil)]
                .members.append(.user(u))
        }
        for bot in b.bots {
            let t = bot.status.allyTeam
            var block = blocks[t] ?? TeamBlock(allyTeam: t, members: [], slots: slots, pve: nil)
            if isPvE(bot) { block.pve = bot.shortName }
            block.members.append(.bot(bot))
            blocks[t] = block
        }
        let ordered = blocks.values.sorted { a, c in
            if (a.pve == nil) != (c.pve == nil) { return a.pve == nil }
            return a.allyTeam < c.allyTeam
        }
        return (ordered, b.spectators)
    }

    /// The commander number for a newcomer: the lowest one nobody uses.
    static func freeTeam(_ b: Battle, excluding name: String? = nil) -> Int {
        let used = Set(b.players.filter { $0.user.name != name }.map(\.status.team)
                       + b.bots.filter { $0.name != name }.map(\.status.team))
        return (0...).first { !used.contains($0) }!
    }

    /// The ally team after every one in use, for a PvE AI.
    static func freeAllyTeam(_ b: Battle, teams: Int) -> Int {
        let used = b.players.map(\.status.allyTeam) + b.bots.map(\.status.allyTeam)
        return max(teams, (used.max() ?? -1) + 1)
    }

    /// A member's status after being dropped on an ally team, or on Spectators (nil).
    static func moved(_ m: RoomMember, to allyTeam: Int?, in b: Battle) -> BattleStatus {
        var s = m.status
        guard let allyTeam else {
            s.isPlayer = false
            s.ready = false
            return s
        }
        if !s.isPlayer { s.team = freeTeam(b, excluding: m.name) }
        s.isPlayer = true
        s.allyTeam = allyTeam
        return s
    }

    /// Players move themselves; the boss moves anyone and any bot; a bot's owner moves it.
    static func canMove(_ m: RoomMember, me: UserID?, in b: Battle) -> Bool {
        guard let me else { return false }
        if b.bosses.contains(me) { return !(m.bot.map(isPvE) ?? false) }
        switch m {
        case .user(let u): return u.id == me
        case .bot(let bot): return bot.owner == me && !isPvE(bot)
        }
    }

    static func isBoss(_ me: UserID?, _ b: Battle) -> Bool { me.map(b.bosses.contains) ?? false }

    /// Applies a drop through the lobby service: own status, a bot update, or a force.
    static func applyMove(_ m: RoomMember, to allyTeam: Int?, in b: Battle, me: UserID?, lobby: LobbyService) async throws {
        let s = moved(m, to: allyTeam, in: b)
        switch m {
        case .user(let u) where u.id == me:
            try await lobby.setMyStatus(s, colour: nil)
        case .user(let u):
            try await lobby.force(u.user.name, status: s)
        case .bot(var bot):
            guard allyTeam != nil else { throw LobbyError.refused("Bots cannot spectate; remove it instead") }
            bot.status = s
            try await lobby.updateBot(bot)
        }
    }
}

// MARK: Bots

/// BARb's profiles as BAR's Chobby lists them (aicustomdata.lua): a difficulty and a
/// style. Profiles ais.json adds later show with their own name.
struct BotProfile: Identifiable, Hashable {
    var key: String
    var difficulty: String
    var style: String
    /// Chobby's rank picture for the profile, 0 to 7.
    var rank: Int
    var id: String { key }

    static let chobby: [String: (String, String, Int)] = [
        "easy": ("Easy", "Slow", 1),
        "medium": ("Medium", "Lazy", 2),
        "hard": ("Hard", "Balanced", 4),
        "hard_aggressive": ("Hard", "Aggressive", 6),
    ]

    static func list(_ ai: AIList.Skirmish) -> [BotProfile] {
        ai.profiles.enumerated().map { i, p in
            let c = chobby[p.key]
            return BotProfile(key: p.key, difficulty: c?.0 ?? p.name, style: c?.1 ?? "", rank: c?.2 ?? min(7, i * 2))
        }
    }

    /// "Hard | Balanced", the line under a bot's name.
    static func label(_ key: String?, ai: AIList.Skirmish?) -> String {
        guard let key else { return "" }
        if let c = chobby[key] { return "\(c.0) | \(c.1)" }
        return ai?.profiles.first { $0.key == key }?.name ?? key
    }
}

enum BotRules {
    static func barb(_ d: GameData) -> AIList.Skirmish? { d.ais.skirmish.first { $0.shortName == "BARb" } }
    static func pve(_ d: GameData) -> [AIList.LuaAI] { d.ais.lua.filter { $0.ownAllyTeam == true } }
    /// The Simple AIs, folded under Other AIs. Never the testing AIs.
    static func others(_ d: GameData) -> [AIList.LuaAI] {
        d.ais.lua.filter { $0.ownAllyTeam != true && $0.name.hasPrefix("Simple") }
    }

    /// The difficulty option of a PvE AI (raptor_difficulty, scav_difficulty).
    static func difficultyOption(_ ai: AIList.LuaAI, _ d: GameData) -> ModOption? {
        ai.modoptions?.first { $0.key.hasSuffix("_difficulty") }.flatMap { d.modOptions.option($0.key) }
    }

    static func present(_ shortName: String, in b: Battle) -> BattleBot? { b.bots.first { $0.shortName == shortName } }

    /// A seat on `allyTeam` for a new skirmish or Simple AI.
    static func status(allyTeam: Int, side: Int, in b: Battle) -> BattleStatus {
        BattleStatus(ready: true, team: RoomRules.freeTeam(b), allyTeam: allyTeam, isPlayer: true, side: side)
    }

    /// The modoptions a faction needs (Legion: experimentallegionfaction=1) that the room lacks.
    static func neededOptions(side: Int, _ d: GameData, in b: Battle) -> [String: String] {
        guard d.factions.factions.indices.contains(side) else { return [:] }
        let needs = d.factions.factions[side].needsModoptions
        let defaults = d.modOptions.defaults
        return needs.filter { k, v in (b.modOptions[k] ?? defaults[k]) != v }
    }

    /// Adds Raptors or Scavengers on an ally team of their own, at `difficulty`.
    static func addPvE(_ ai: AIList.LuaAI, difficulty: String?, teams: Int, in b: Battle, _ d: GameData,
                       lobby: LobbyService) async throws {
        guard present(ai.name, in: b) == nil else { throw LobbyError.refused("\(ai.title) are already in this game") }
        let s = BattleStatus(ready: true, team: RoomRules.freeTeam(b), allyTeam: RoomRules.freeAllyTeam(b, teams: teams),
                             isPlayer: true, side: 0)
        _ = try await lobby.addBot(shortName: ai.name, version: nil, options: [:], status: s)
        if let opt = difficultyOption(ai, d), let difficulty, difficulty != opt.def?.scriptValue {
            try await lobby.setModOptions([opt.key: difficulty])
        }
    }

    /// The team for the i-th pick in snake order: 0 1 1 0 0 1 for two teams.
    static func snake(_ i: Int, teams: Int) -> Int {
        let t = max(1, teams), round = i / t, pos = i % t
        return round % 2 == 0 ? pos : t - 1 - pos
    }

    /// Fills every free seat with BARb at `profile`, Random faction.
    static func fill(_ b: Battle, teams: Int, slots: Int, profile: String, _ d: GameData, lobby: LobbyService) async throws {
        guard let barb = barb(d) else { return }
        let random = d.factions.factions.firstIndex { $0.key == "random" } ?? 0
        var battle = b
        for block in RoomRules.layout(b, teams: teams, slotsPerTeam: slots).teams where block.pve == nil {
            for _ in 0..<block.freeSlots {
                guard battle.playerCount < battle.maxPlayers else { return }
                let s = status(allyTeam: block.allyTeam, side: random, in: battle)
                let bot = try await lobby.addBot(shortName: barb.shortName, version: barb.version,
                                                 options: ["profile": profile], status: s)
                battle.bots.append(bot)
            }
        }
    }

    /// Spreads the humans over `teams` ally teams by rank, highest first, in snake order
    /// (1 2 2 1 1 2 ...) so no team gets every top player; name breaks ties. The lobby's
    /// rank (0 to 7) stands in for Chobby's skill balance. Bots after them.
    static func balance(_ b: Battle, teams: Int, me: UserID?, lobby: LobbyService) async throws {
        let humans = b.players.sorted { ($0.user.rank, $1.user.name) > ($1.user.rank, $0.user.name) }
        for (i, u) in humans.enumerated() {
            var s = u.status
            s.allyTeam = snake(i, teams: teams)
            if s.allyTeam == u.status.allyTeam { continue }
            if u.id == me { try await lobby.setMyStatus(s, colour: nil) } else { try await lobby.force(u.user.name, status: s) }
        }
        for (i, bot) in b.bots.filter({ !RoomRules.isPvE($0) }).enumerated() {
            var nb = bot
            nb.status.allyTeam = (humans.count + i) % teams
            if nb.status.allyTeam != bot.status.allyTeam { try await lobby.updateBot(nb) }
        }
    }
}

// MARK: Start boxes

enum StartBoxes {
    /// The map's own boxes when its set has `teams` of them, otherwise BAR's simple
    /// splits: two sides, then corners.
    static func forTeams(_ teams: Int, map: GameMap?) -> [Int: StartBox] {
        if let mb = map?.startBoxes, mb.count == teams {
            return Dictionary(uniqueKeysWithValues: mb.map {
                ($0.allyTeam, StartBox(left: $0.left, top: $0.top, right: $0.right, bottom: $0.bottom))
            })
        }
        switch teams {
        case 2: return [0: StartBox(left: 0, top: 0, right: 0.25, bottom: 1), 1: StartBox(left: 0.75, top: 0, right: 1, bottom: 1)]
        case 3: return [0: StartBox(left: 0, top: 0, right: 0.3, bottom: 0.3),
                        1: StartBox(left: 0.7, top: 0.7, right: 1, bottom: 1),
                        2: StartBox(left: 0.7, top: 0, right: 1, bottom: 0.3)]
        default:
            let corners = [StartBox(left: 0, top: 0, right: 0.3, bottom: 0.3), StartBox(left: 0.7, top: 0.7, right: 1, bottom: 1),
                           StartBox(left: 0.7, top: 0, right: 1, bottom: 0.3), StartBox(left: 0, top: 0.7, right: 0.3, bottom: 1)]
            return Dictionary(uniqueKeysWithValues: (0..<min(teams, 4)).map { ($0, corners[$0]) })
        }
    }

    /// Replaces the room's boxes with `boxes` through the autohost.
    static func apply(_ boxes: [Int: StartBox], over current: [Int: StartBox], lobby: LobbyService) async throws {
        for t in current.keys where boxes[t] == nil { try await lobby.setStartBox(nil, allyTeam: t) }
        for (t, box) in boxes.sorted(by: { $0.key < $1.key }) where current[t] != box {
            try await lobby.setStartBox(box, allyTeam: t)
        }
    }
}

// MARK: Speed line

/// Whether this phone keeps up with the room (docs/lobby-design.md, Game speed), by the
/// rooms list's rule (Home/Pace.swift), until the lobby carries each player's tier.
struct SpeedRating: Equatable {
    var full: Bool
    var line: String

    static func rate(_ b: Battle, map: GameMap?, maxUnits: Int, tier: String) -> SpeedRating {
        let why = Pace.reasons(players: b.playerCount, unitCap: maxUnits, map: map, tier: tier)
        return why.isEmpty ? SpeedRating(full: true, line: "Full speed")
                           : SpeedRating(full: false, line: "Phones may slow this: " + why.joined(separator: ", "))
    }
}
