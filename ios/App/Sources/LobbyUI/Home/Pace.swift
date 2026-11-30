import BarLobby
import Foundation

/// The slowest-player warning on a room row (lobby-design.md, Game speed). BAR runs no
/// faster than its slowest player's machine. In the list only this phone is known, so a
/// row warns when this phone is not rated for the room at its full size. The tier limits
/// are the room screen's (Room/RoomLogic.swift, SpeedRating): low up to 4 players at
/// 1000 units, medium 6 at 1500, high 8 at 2000, no map above 16x16. Units are judged as
/// a total (players times the cap) so a 1v1 at BAR's default 2000 is not flagged.
enum Pace {
    /// BAR's default maxunits when the room has not set it.
    static let defaultUnitCap = 2_000

    static func limits(tier: String) -> (players: Int, units: Int) {
        tier == "low" ? (4, 1000) : tier == "medium" ? (6, 1500) : (8, 2000)
    }

    /// nil when this phone is rated for the room; else the short reason.
    static func warning(for room: Room, tier: String, map: GameMap?) -> String? {
        let lim = limits(tier: tier)
        var why: [String] = []
        let players = max(room.summary.players, room.summary.maxPlayers)
        if players > lim.players { why.append("\(players) players") }
        let units = room.extras.unitCap ?? defaultUnitCap
        if players * units > lim.players * lim.units { why.append("\(players) x \(units) units") }
        if let m = map, m.size.x * m.size.z > 256 { why.append("\(m.sizeLabel) map") }
        return why.isEmpty ? nil : why.joined(separator: ", ")
    }
}
