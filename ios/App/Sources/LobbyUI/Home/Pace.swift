import BarLobby
import Foundation

/// The app's side of the slowest-player rule (BarLobby's `Pace`, unit tested there): the
/// same rule fed from a room row or the room screen's map.
extension Pace {
    static func reasons(players: Int, unitCap: Int?, map: GameMap?, tier: String,
                        capUnknownIsDefault: Bool = true) -> [String] {
        reasons(players: players, unitCap: unitCap, mapSize: map.map { ($0.size.x, $0.size.z) }, tier: tier,
                capUnknownIsDefault: capUnknownIsDefault)
    }

    /// The rooms list's warning; nil when this phone keeps up.
    static func warning(for room: Room, tier: String, map: GameMap?, capUnknownIsDefault: Bool = true) -> String? {
        warning(room.summary, pve: room.extras.pve != nil, unitCap: room.extras.unitCap,
                mapSize: map.map { ($0.size.x, $0.size.z) }, tier: tier, capUnknownIsDefault: capUnknownIsDefault)
    }

    /// The "Fits a phone" chip: no warning (by `warning(for:)`) and a room the phone can go into.
    static func fitsPhone(_ room: Room, tier: String, map: GameMap?, official: Bool, phoneMaps: Set<String>?) -> Bool {
        fitsPhone(room.summary, pve: room.extras.pve != nil, unitCap: room.extras.unitCap,
                  mapSize: map.map { ($0.size.x, $0.size.z) }, tier: tier, official: official, phoneMaps: phoneMaps)
    }
}
