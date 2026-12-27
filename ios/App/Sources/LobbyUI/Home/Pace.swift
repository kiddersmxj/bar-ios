import BarLobby
import Foundation

/// The slowest-player rule (lobby-design.md, Game speed), one rule for the rooms list
/// and the room screen. BAR runs no faster than its slowest player's machine; only this
/// phone is known, so a room is judged against this phone's tier. Tier limits: low up to
/// 4 players at 1000 units each, medium 6 at 1500, high 8 at 2000, no map above 16x16.
/// Units are judged as a total (players in the room, bots included, at least 2, times the
/// per-player cap), so a 1v1 at BAR's default 2000 is fine on a Medium phone.
enum Pace {
    /// BAR's default maxunits when the room has not set it.
    static let defaultUnitCap = 2_000

    static func limits(tier: String) -> (players: Int, units: Int) {
        tier == "low" ? (4, 1000) : tier == "medium" ? (6, 1500) : (8, 2000)
    }

    /// Why this phone may slow the room; empty when it keeps up.
    static func reasons(players: Int, unitCap: Int?, map: GameMap?, tier: String) -> [String] {
        let lim = limits(tier: tier)
        let n = max(2, players), cap = unitCap ?? defaultUnitCap
        var why: [String] = []
        if n > lim.players { why.append("\(n) players") }
        if n * cap > lim.players * lim.units { why.append("\(n) x \(cap) units") }
        if let m = map, m.size.x * m.size.z > 256 { why.append("\(m.sizeLabel) map") }
        return why
    }

    /// The rooms list's warning; nil when this phone keeps up.
    static func warning(for room: Room, tier: String, map: GameMap?) -> String? {
        // Players unknown (BAR's lobby, other rooms): judge the room at its size.
        let s = room.summary
        let why = reasons(players: s.playersKnown ? s.players : s.maxPlayers, unitCap: room.extras.unitCap, map: map, tier: tier)
        return why.isEmpty ? nil : why.joined(separator: ", ")
    }
}
