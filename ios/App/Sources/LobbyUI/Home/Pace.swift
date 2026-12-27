import BarLobby
import Foundation

/// The slowest-player rule (lobby-design.md, Game speed), one rule for the rooms list
/// and the room screen. BAR runs no faster than its slowest player's machine; only this
/// phone is known, so a room is judged against this phone's tier. Tier limits: low up to
/// 4 players at 1000 units each, medium 6 at 1500, high 8 at 2000, no map above 16x16.
/// Units are judged as a total (players in the room, bots included, at least 2, times the
/// per-player cap), so a 1v1 at BAR's default 2000 is fine on a Medium phone. BAR's
/// official lobby does not send other rooms' unit caps, so there the rooms list judges
/// units only when the cap is known; on our server an unset cap means BAR's default.
enum Pace {
    /// BAR's default maxunits when the room has not set it.
    static let defaultUnitCap = 2_000

    static func limits(tier: String) -> (players: Int, units: Int) {
        tier == "low" ? (4, 1000) : tier == "medium" ? (6, 1500) : (8, 2000)
    }

    /// Why this phone may slow the room; empty when it keeps up. `capUnknownIsDefault`
    /// false: a nil cap is not known (BAR's lobby), so units are not judged.
    static func reasons(players: Int, unitCap: Int?, map: GameMap?, tier: String,
                        capUnknownIsDefault: Bool = true) -> [String] {
        let lim = limits(tier: tier)
        let n = max(2, players)
        var why: [String] = []
        if n > lim.players { why.append("\(n) players") }
        if let cap = unitCap ?? (capUnknownIsDefault ? defaultUnitCap : nil), n * cap > lim.players * lim.units {
            why.append("\(n) x \(cap) units")
        }
        if let m = map, m.size.x * m.size.z > 256 { why.append("\(m.sizeLabel) map") }
        return why
    }

    /// The rooms list's warning; nil when this phone keeps up.
    static func warning(for room: Room, tier: String, map: GameMap?, capUnknownIsDefault: Bool = true) -> String? {
        // Players unknown (BAR's lobby, other rooms): judge the room at its size.
        let s = room.summary
        let why = reasons(players: s.playersKnown ? s.players : s.maxPlayers, unitCap: room.extras.unitCap, map: map,
                          tier: tier, capUnknownIsDefault: capUnknownIsDefault)
        return why.isEmpty ? nil : why.joined(separator: ", ")
    }
}
