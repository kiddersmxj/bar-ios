import Foundation

/// The slowest-player rule (lobby-design.md, Game speed), one rule for the rooms list's
/// warning, its "Fits a phone" filter and the room screen. BAR runs no faster than its
/// slowest player's machine; only this phone is known, so a room is judged against this
/// phone's tier. Tier limits: low up to 4 players at 1000 units each, medium 6 at 1500,
/// high 8 at 2000, no map above 16x16. Units are judged as a total (players in the room,
/// bots included, at least 2, times the per-player cap), so a 1v1 at BAR's default 2000 is
/// fine on a Medium phone. BAR's official lobby does not send other rooms' unit caps, so
/// there the rooms list judges units only when the cap is known; on an own server an unset cap
/// means BAR's default.
public enum Pace {
    /// BAR's default maxunits when the room has not set it.
    public static let defaultUnitCap = 2_000

    public static func limits(tier: String) -> (players: Int, units: Int) {
        tier == "low" ? (4, 1000) : tier == "medium" ? (6, 1500) : (8, 2000)
    }

    /// Why this phone may slow the room; empty when it keeps up. `capUnknownIsDefault`
    /// false: a nil cap is not known (BAR's lobby), so units are not judged. `mapSize` is
    /// BAR's size label (nil when the map is not in the game data).
    public static func reasons(players: Int, unitCap: Int?, mapSize: (x: Int, z: Int)?, tier: String,
                               capUnknownIsDefault: Bool = true) -> [String] {
        let lim = limits(tier: tier)
        let n = max(2, players)
        var why: [String] = []
        if n > lim.players { why.append("\(n) players") }
        if let cap = unitCap ?? (capUnknownIsDefault ? defaultUnitCap : nil), n * cap > lim.players * lim.units {
            why.append("\(n) x \(cap) units")
        }
        if let m = mapSize, m.x * m.z > 256 { why.append("\(m.x)x\(m.z) map") }
        return why
    }

    /// The players a rooms list row is judged at. Known counts as they are; BAR's lobby
    /// sends none for other rooms, so there the room's team layout (team size times teams,
    /// at most the room's size), else the room's size. PvE rooms have no layout to go by.
    public static func listPlayers(_ s: BattleSummary, pve: Bool) -> Int {
        if s.playersKnown { return s.players }
        if !pve, let size = s.teamSize, let n = s.teamCount, size > 0, n > 0 {
            return min(s.maxPlayers, size * n)
        }
        return s.maxPlayers
    }

    /// The rooms list's warning; nil when this phone keeps up.
    public static func warning(_ s: BattleSummary, pve: Bool, unitCap: Int?, mapSize: (x: Int, z: Int)?,
                               tier: String, capUnknownIsDefault: Bool = true) -> String? {
        let why = reasons(players: listPlayers(s, pve: pve), unitCap: unitCap, mapSize: mapSize, tier: tier,
                          capUnknownIsDefault: capUnknownIsDefault)
        return why.isEmpty ? nil : why.joined(separator: ", ")
    }

    /// The "Fits a phone" filter: exactly the rooms with no warning that the phone can go
    /// into. On BAR's lobby (`official`) that also means not locked and not passworded
    /// (the phone has no password for a stranger's room); ranked and maps outside the
    /// own server's game data are fine, since BAR's maps download from its mirrors. On an own server
    /// also unranked, at most 4 v 4, unit cap 1000 or less and a map in `phoneMaps` (the
    /// BAR Mobile maps; nil when the game data is not loaded, which lets every map through).
    public static func fitsPhone(_ s: BattleSummary, pve: Bool, unitCap: Int?, mapSize: (x: Int, z: Int)?,
                                 tier: String, official: Bool, phoneMaps: Set<String>?) -> Bool {
        if warning(s, pve: pve, unitCap: unitCap, mapSize: mapSize, tier: tier, capUnknownIsDefault: !official) != nil {
            return false
        }
        if official { return !s.locked && !s.passworded }
        if s.ranked || s.maxPlayers > 8 { return false }
        if let cap = unitCap, cap > 1000 { return false }
        if let phoneMaps, !phoneMaps.contains(s.map) { return false }
        return true
    }
}

/// Watching a running game: the engine simulates every frame from the game's start before
/// it shows the present, drawing little meanwhile, while the game goes on. Estimates for the
/// iPhone 12 from public BAR replays at full speed on a Mac through the phone's drawing
/// path, scaled by the phone's own measured sim speed (docs/lobby-client.md, Watching a
/// running game). Team games slow down most as armies grow; late PvE games may never be
/// caught.
public enum CatchUp {
    public enum Kind: Sendable { case duel, team, pve }

    /// Game seconds the phone simulates per wall second, for each 5 game minutes from the
    /// start; the last holds after.
    static func rates(_ k: Kind) -> [Double] {
        switch k {
        case .duel: return [25, 22, 18, 14, 11, 9]
        case .team: return [12, 8, 3, 2, 2]
        case .pve: return [6, 3, 1.2, 0.8]
        }
    }

    /// A 1v1 (two seats), a game against Raptors or Scavengers, or any other team game.
    public static func kind(maxPlayers: Int, pve: Bool) -> Kind {
        pve ? .pve : maxPlayers == 2 ? .duel : .team
    }

    /// Wall seconds to catch up with a game `gameAge` seconds old; nil when the phone
    /// would not catch it within `giveUp` seconds.
    public static func seconds(gameAge: TimeInterval, kind: Kind, giveUp: TimeInterval = 1_800) -> TimeInterval? {
        let r = rates(kind)
        var t = 0.0, g = 0.0
        while g < gameAge + t {
            if t >= giveUp { return nil }
            g += r[min(r.count - 1, Int(g / 300))]
            t += 1
        }
        return t
    }

    /// The line to show before watching; nil when catching up takes a minute or less.
    /// `gameAge` nil: BAR did not say when the game started.
    public static func warning(gameAge: TimeInterval?, kind: Kind) -> String? {
        guard let age = gameAge else { return "Started before you came: catching up can take minutes" }
        guard let s = seconds(gameAge: age, kind: kind) else { return "Too far along for a phone to catch up" }
        if s <= 60 { return nil }
        return "Catching up takes about \(Int((s / 60).rounded(.up))) min"
    }
}
