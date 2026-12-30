import XCTest
@testable import BarLobby

/// What the friends list shows and offers, per backend: BAR (none of the three
/// abilities), our own server (room invites, knows where users are, no parties), LocalLobby (all).
final class FriendActionTests: XCTestCase {
    private struct Abilities { var knows: Bool, roomInvites: Bool, parties: Bool }
    private let bar = Abilities(knows: false, roomInvites: false, parties: false)
    private let own = Abilities(knows: true, roomInvites: true, parties: false)
    private let local = Abilities(knows: true, roomInvites: true, parties: true)

    private func offer(_ u: User, _ a: Abilities, myRoom: BattleID? = nil, party: Party? = nil) -> FriendAction {
        .offer(for: u, myRoom: myRoom, party: party, knowsWhereUsersAre: a.knows,
               hasRoomInvites: a.roomInvites, hasParties: a.parties)
    }

    private let idle = User(id: "1", name: "alex")
    private let inRoom = User(id: "2", name: "sam", battleID: 7)
    private let playing = User(id: "3", name: "jo", inGame: true, battleID: 8)
    private let away = User(id: "4", name: "kim", away: true)
    private let offline = User(id: "5", name: "lee", online: false)

    func testSpringLobbyAbilitiesPerServer() {
        var o = SpringLobby.Options()
        let ownServerLobby = SpringLobby(options: o)
        XCTAssertTrue(ownServerLobby.knowsWhereUsersAre)
        XCTAssertTrue(ownServerLobby.hasRoomInvites)
        XCTAssertFalse(ownServerLobby.hasParties)
        o.server = .bar
        let barLobby = SpringLobby(options: o)
        XCTAssertFalse(barLobby.knowsWhereUsersAre)
        XCTAssertFalse(barLobby.hasRoomInvites)
        XCTAssertFalse(barLobby.hasParties)
        let localLobby = LocalLobby()
        XCTAssertTrue(localLobby.knowsWhereUsersAre && localLobby.hasRoomInvites && localLobby.hasParties)
    }

    func testBarOffersNothingOutsideOurRoom() {
        for u in [idle, inRoom, playing, away, offline] {
            XCTAssertEqual(offer(u, bar), .none, u.name)
            XCTAssertEqual(offer(u, bar, myRoom: 9), .none, u.name)
        }
    }

    func testBarShowsFriendsOutsideOurRoomAsJustOnline() {
        for u in [idle, inRoom, playing, away] {
            XCTAssertTrue(u.whereUnknown(knowsWhereUsersAre: false, myRoom: 9), u.name)
            XCTAssertEqual(u.seen(knowsWhereUsersAre: false, myRoom: 9).presence, .lobby, u.name)
        }
        // Offline is known (REMOVEUSER), and nothing is unknown where the server tells all.
        XCTAssertFalse(offline.whereUnknown(knowsWhereUsersAre: false, myRoom: nil))
        XCTAssertEqual(offline.seen(knowsWhereUsersAre: false, myRoom: nil).presence, .offline)
        XCTAssertFalse(playing.whereUnknown(knowsWhereUsersAre: true, myRoom: nil))
        XCTAssertEqual(playing.seen(knowsWhereUsersAre: true, myRoom: nil), playing)
    }

    func testBarTrustsStatusInOurOwnRoom() {
        // In our room BAR sends their CLIENTSTATUS, so in game is real.
        let mate = User(id: "6", name: "rowan", inGame: true, battleID: 9)
        XCTAssertFalse(mate.whereUnknown(knowsWhereUsersAre: false, myRoom: 9))
        XCTAssertEqual(mate.seen(knowsWhereUsersAre: false, myRoom: 9).presence, .playing(9))
        XCTAssertEqual(offer(mate, bar, myRoom: 9), .watch(9))
        let waiting = User(id: "7", name: "ash", battleID: 9)
        XCTAssertEqual(offer(waiting, bar, myRoom: 9), .none)
        // A stale in-game bit after they left our room is dropped.
        let left = User(id: "8", name: "ivy", inGame: true)
        XCTAssertEqual(left.seen(knowsWhereUsersAre: false, myRoom: 9).presence, .lobby)
    }

    func testOwnJoinsAndWatchesButInvitesOnlyToRooms() {
        XCTAssertEqual(offer(inRoom, own), .join(7))
        XCTAssertEqual(offer(playing, own), .watch(8))
        XCTAssertEqual(offer(inRoom, own, myRoom: 7), .none)
        XCTAssertEqual(offer(offline, own), .none)
        // Out of a room the invite would be to a party, which our own lobby has not.
        XCTAssertEqual(offer(idle, own), .none)
        XCTAssertEqual(offer(away, own), .none)
        XCTAssertEqual(offer(idle, own, myRoom: 9), .invite)
        XCTAssertEqual(offer(away, own, myRoom: 9), .invite)
    }

    func testPartyInvitesWhereThereAreParties() {
        XCTAssertEqual(offer(idle, local), .invite)
        let p = Party(id: "p", leader: "0", members: [idle], invited: [away])
        XCTAssertEqual(offer(idle, local, party: p), .none)
        XCTAssertEqual(offer(away, local, party: p), .none)
        // In a room the invite is to the room, party or not.
        XCTAssertEqual(offer(idle, local, myRoom: 9, party: p), .invite)
    }
}
