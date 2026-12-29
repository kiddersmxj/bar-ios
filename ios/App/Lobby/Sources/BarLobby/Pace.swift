import Foundation

/// The slowest-player rule (lobby-design.md, Game speed), one rule for the rooms list's
/// warning, its "Fits a phone" filter and the room screen. BAR runs no faster than its
/// slowest player's machine; only this phone is known, so a room is judged against this
/// phone's tier. Tier limits: low up to 4 players at 1000 units each, medium 6 at 1500,
/// high 8 at 2000, no map above 16x16. Units are judged as a total (players in the room,
/// bots included, at least 2, times the per-player cap), so a 1v1 at BAR's default 2000 is
/// fine on a Medium phone. BAR's official lobby does not send other rooms' unit caps, so
/// there the rooms list judges units only when the cap is known; on our server an unset cap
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
    /// own server's game data are fine, since BAR's maps download from its mirrors. On our server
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
