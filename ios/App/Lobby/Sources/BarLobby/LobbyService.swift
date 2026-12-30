import Foundation

// The lobby as the screens see it, shaped on BAR's own lobby model: the Spring lobby
// protocol as Chobby speaks it to Teiserver (and uberserver), with Tachyon later
// (docs/cross-play.md). Battles are opened by autohosts (bot accounts); players join them,
// set their battle status (team, ally team, side, ready, spectator), add bots, and ask the
// autohost for map and option changes. When the autohost's game starts, every player
// connects to it with the battle's address and their script password.
//
// A backend implements LobbyService. LocalLobby implements it in memory so screens can be
// built and tested first (docs/lobby-client.md).

public typealias UserID = String
public typealias BattleID = Int

/// The engine this app runs: Recoil 2026.09.03, rebased onto tomjn's
/// macos/release-2026.09.03 (docs/ios-build.md). The one place its version is written;
/// a game needs the same engine on every machine, so BAR rooms on another are hidden.
public enum PhoneEngine {
    public static let version = "2026.09.03"

    /// Whether a room's engine ("spring 2026.09.03", "recoil_2026.09.03") is this one.
    public static func runs(_ engine: String, version: String = PhoneEngine.version) -> Bool {
        engine.split(whereSeparator: { $0 == " " || $0 == "_" }).last.map(String.init) == version
    }
}

/// A lobby account (Spring protocol: a "client"; autohosts are users with `isBot`).
public struct User: Codable, Sendable, Hashable, Identifiable {
    public var id: UserID
    /// Also the name in the start script: letters, digits, _ - [ ], up to 32.
    public var name: String
    public var country: String
    public var isBot: Bool
    public var inGame: Bool
    public var away: Bool
    /// The battle the user is in, if any.
    public var battleID: BattleID?
    /// Connected to the lobby now. Friends lists include offline friends.
    public var online: Bool
    /// When the current away or in-game state began; for an offline user, last seen.
    public var since: Date?
    /// Who the server says this is: the Tailscale login on our server ("rowan@github").
    public var login: String?
    /// The device the user connected from ("iphone-12"), or nil.
    public var device: String?
    /// Connected with a PC lobby (Chobby, bar-lobby) rather than the phone app.
    public var isPC: Bool
    /// BAR's rank, 0 to 7 (Chobby's ranks/<n>.png is rank + 1).
    public var rank: Int

    public init(id: UserID, name: String, country: String = "", isBot: Bool = false,
                inGame: Bool = false, away: Bool = false, battleID: BattleID? = nil,
                online: Bool = true, since: Date? = nil, login: String? = nil, device: String? = nil,
                isPC: Bool = false, rank: Int = 0) {
        self.id = id; self.name = name; self.country = country; self.isBot = isBot
        self.inGame = inGame; self.away = away; self.battleID = battleID
        self.online = online; self.since = since; self.login = login; self.device = device
        self.isPC = isPC; self.rank = rank
    }

    /// Presence as the friends list shows it, from Chobby's user states.
    public enum Presence: Sendable, Hashable { case offline, lobby, away, inRoom(BattleID), playing(BattleID?) }
    public var presence: Presence {
        if !online { return .offline }
        if inGame { return .playing(battleID) }
        if let battleID { return .inRoom(battleID) }
        return away ? .away : .lobby
    }

    /// True when the lobby cannot say where this online user is: the server does not send
    /// other rooms' members and statuses (BAR to an honest client, docs/cross-play.md,
    /// Where a friend is) and they are not in `myRoom`, the room we are in.
    public func whereUnknown(knowsWhereUsersAre: Bool, myRoom: BattleID?) -> Bool {
        guard online, !knowsWhereUsersAre else { return false }
        return battleID == nil || battleID != myRoom
    }

    /// This user as far as the lobby really knows: where it cannot say, room, in-game and
    /// away are dropped (they may be stale from when the user was in our room), leaving
    /// just online.
    public func seen(knowsWhereUsersAre: Bool, myRoom: BattleID?) -> User {
        guard whereUnknown(knowsWhereUsersAre: knowsWhereUsersAre, myRoom: myRoom) else { return self }
        var u = self
        u.battleID = nil; u.inGame = false; u.away = false
        return u
    }
}

/// What a friend's row and sheet offer: only what the lobby knows and can do.
public enum FriendAction: Equatable, Sendable {
    case join(BattleID), watch(BattleID), invite, none

    /// Join an open room or watch a running game when the lobby knows where the friend
    /// is; otherwise invite them to our room (needs `hasRoomInvites`) or, out of a room,
    /// to the party (needs `hasParties`), unless they are already in it or asked.
    public static func offer(for u: User, myRoom: BattleID?, party: Party?, knowsWhereUsersAre: Bool,
                             hasRoomInvites: Bool, hasParties: Bool) -> FriendAction {
        if u.whereUnknown(knowsWhereUsersAre: knowsWhereUsersAre, myRoom: myRoom) {
            return inviteOffer(u, myRoom: myRoom, party: party, hasRoomInvites: hasRoomInvites, hasParties: hasParties)
        }
        switch u.presence {
        case .offline: return .none
        case .playing(let b?): return .watch(b)
        case .playing(nil): return .none
        case .inRoom(let b) where b == myRoom: return .none
        case .inRoom(let b): return .join(b)
        case .lobby, .away:
            return inviteOffer(u, myRoom: myRoom, party: party, hasRoomInvites: hasRoomInvites, hasParties: hasParties)
        }
    }

    private static func inviteOffer(_ u: User, myRoom: BattleID?, party: Party?, hasRoomInvites: Bool,
                                    hasParties: Bool) -> FriendAction {
        if myRoom != nil { return hasRoomInvites ? .invite : .none }
        guard hasParties else { return .none }
        if let p = party, p.members.contains(where: { $0.id == u.id }) || p.invited.contains(where: { $0.id == u.id }) {
            return .none
        }
        return .invite
    }
}

/// A user's or bot's state in a battle (Spring protocol: MYBATTLESTATUS / CLIENTBATTLESTATUS).
public struct BattleStatus: Codable, Sendable, Hashable {
    public enum Sync: String, Codable, Sendable { case unknown, synced, unsynced }
    public var ready: Bool
    /// The commander this player controls; players sharing a team number share units.
    public var team: Int
    public var allyTeam: Int
    /// false: a spectator (team and allyTeam are then ignored).
    public var isPlayer: Bool
    /// 0 to 100, extra resource income in percent.
    public var handicap: Int
    /// Has the battle's game and map. Autohosts refuse to start while a player is unsynced.
    public var sync: Sync
    /// Index into factions.json's order (Armada 0, Cortex 1, Random 2, Legion 3).
    public var side: Int

    public init(ready: Bool = false, team: Int = 0, allyTeam: Int = 0, isPlayer: Bool = true,
                handicap: Int = 0, sync: Sync = .synced, side: Int = 0) {
        self.ready = ready; self.team = team; self.allyTeam = allyTeam; self.isPlayer = isPlayer
        self.handicap = handicap; self.sync = sync; self.side = side
    }

    public static let spectator = BattleStatus(isPlayer: false)
}

/// RGB 0 to 1, as the start script writes it.
public struct TeamColour: Codable, Sendable, Hashable {
    public var r: Double, g: Double, b: Double
    public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
}

public struct BattleUser: Codable, Sendable, Hashable, Identifiable {
    public var user: User
    public var status: BattleStatus
    public var colour: TeamColour
    public var id: UserID { user.id }
    public var isSpectator: Bool { !status.isPlayer }
}

/// A bot in a battle (Spring protocol: ADDBOT). Owned by the user who added it.
public struct BattleBot: Codable, Sendable, Hashable, Identifiable {
    /// The start script's ShortName and Version: "BARb"/"stable", or a Lua AI with no
    /// version ("RaptorsAI", "ScavengersAI", "SimpleAI").
    public var shortName: String
    public var version: String?
    /// Bot names are unique in a battle and serve as its id.
    public var name: String
    public var owner: UserID
    public var status: BattleStatus
    public var colour: TeamColour
    /// The AI's options (BARb: profile = easy | medium | hard | hard_aggressive).
    public var options: [String: String]
    public var id: String { name }
}

/// An open vote in a room (SPADS: !cv, !vote): who called it, who said yes and no, how
/// many yes votes pass it and when it runs out.
public struct RoomVote: Codable, Sendable, Hashable {
    /// What passes: "start" or "forcestart" on our lobby; on BAR's, SPADS's own words for
    /// the command ("set map Comet Catcher Remake 1.8", "boss alice", "bKick bob").
    public var command: String
    public var by: UserID
    public var yes: [UserID]
    public var no: [UserID]
    public var need: Int
    public var ends: Date
    public init(command: String, by: UserID, yes: [UserID], no: [UserID], need: Int, ends: Date) {
        self.command = command; self.by = by; self.yes = yes; self.no = no; self.need = need; self.ends = ends
    }
}

/// A start box as fractions of the map, 0 at the top left (Spring protocol: ADDSTARTRECT).
public struct StartBox: Codable, Sendable, Hashable {
    public var left: Double, top: Double, right: Double, bottom: Double
    public init(left: Double, top: Double, right: Double, bottom: Double) {
        self.left = left; self.top = top; self.right = right; self.bottom = bottom
    }
}

public struct Battle: Codable, Sendable, Hashable, Identifiable {
    public var id: BattleID
    public var title: String
    /// The autohost that opened it.
    public var founder: UserID
    /// Users the autohost obeys for map, options and start (SPADS: !boss).
    public var bosses: [UserID]
    /// GameMap.name.
    public var map: String
    /// The game archive name.
    public var game: String
    public var engine: String
    public var maxPlayers: Int
    public var passworded: Bool
    public var locked: Bool
    /// The founder is in game: the battle's game is running.
    public var inGame: Bool
    public var users: [BattleUser]
    public var bots: [BattleBot]
    /// Script tags game/modoptions/<key>: what the autohost sends (SPADS: every option of
    /// the game; our rooms: only what differs from the defaults).
    public var modOptions: [String: String]
    /// By ally team.
    public var startBoxes: [Int: StartBox]
    /// When the running game's host came up; nil while the room is in the lobby.
    public var startedAt: Date? = nil
    /// The room's open vote, if any.
    public var vote: RoomVote? = nil

    public var players: [BattleUser] { users.filter { $0.status.isPlayer } }
    public var spectators: [BattleUser] { users.filter(\.isSpectator) }
    public func user(_ id: UserID) -> BattleUser? { users.first { $0.id == id } }
    public var playerCount: Int { players.count + bots.count }
    public var allyTeams: [Int] {
        Array(Set(players.map(\.status.allyTeam) + bots.map(\.status.allyTeam))).sorted()
    }
}

/// What the battle list shows (Spring protocol: BATTLEOPENED and UPDATEBATTLEINFO; on
/// our lobby the room's own list line for the rest, docs/lobby-protocol.md, Room list).
public struct BattleSummary: Codable, Sendable, Hashable, Identifiable {
    public var id: BattleID
    public var title: String
    public var founderName: String
    public var map: String
    public var game: String
    /// Humans playing plus bots. 0 when `playersKnown` is false.
    public var players: Int
    public var maxPlayers: Int
    public var spectators: Int
    public var passworded: Bool
    public var locked: Bool
    public var inGame: Bool
    /// The room's bosses (SPADS: !boss), by name.
    public var bosses: [String]
    public var ranked: Bool
    /// modoptions maxunits, per player; nil when the room has not set it.
    public var unitCap: Int?
    /// The PvE Lua AI in the room ("RaptorsAI", "ScavengersAI"), if any.
    public var pveAI: String?
    /// Bots other than the PvE AI.
    public var bots: Int
    /// When the running game started; nil in the lobby or when not known.
    public var startedAt: Date?
    /// False when the server does not say who is in the room (BAR's lobby, for a client it
    /// does not send full data to): show the count as unknown, not as 0.
    public var playersKnown: Bool
    /// Players a team and the number of teams, where the server says (BAR: `s.battle.teams`
    /// or SPADS's BarManager line); nil when not known.
    public var teamSize: Int?
    public var teamCount: Int?
    /// Set when the room's mod options stop touch controls (TouchCheck). BAR sends script
    /// tags only to a room's members, so for BAR's other rooms this is what the phone saw
    /// when it was last in that room, nil when it never was.
    public var touchBlock: TouchBlock?

    public init(id: BattleID, title: String, founderName: String, map: String, game: String, players: Int,
                maxPlayers: Int, spectators: Int, passworded: Bool, locked: Bool, inGame: Bool,
                bosses: [String] = [], ranked: Bool = false, unitCap: Int? = nil, pveAI: String? = nil,
                bots: Int = 0, startedAt: Date? = nil, playersKnown: Bool = true,
                teamSize: Int? = nil, teamCount: Int? = nil, touchBlock: TouchBlock? = nil) {
        self.id = id; self.title = title; self.founderName = founderName; self.map = map; self.game = game
        self.players = players; self.maxPlayers = maxPlayers; self.spectators = spectators
        self.passworded = passworded; self.locked = locked; self.inGame = inGame
        self.bosses = bosses; self.ranked = ranked; self.unitCap = unitCap; self.pveAI = pveAI
        self.bots = bots; self.startedAt = startedAt; self.playersKnown = playersKnown
        self.teamSize = teamSize; self.teamCount = teamCount; self.touchBlock = touchBlock
    }

    /// The fields a full Battle carries (the room the player is in, and LocalLobby).
    public init(_ b: Battle, founderName: String, userName: (UserID) -> String) {
        let pve = b.bots.first { Self.pveAIs.contains($0.shortName) }
        self.init(id: b.id, title: b.title, founderName: founderName, map: b.map, game: b.game,
                  players: b.playerCount, maxPlayers: b.maxPlayers, spectators: b.spectators.count,
                  passworded: b.passworded, locked: b.locked, inGame: b.inGame,
                  bosses: b.bosses.map(userName),
                  ranked: b.modOptions["ranked_game"].map { $0 == "1" || $0 == "true" } ?? false,
                  unitCap: b.modOptions["maxunits"].flatMap { Double($0) }.map { Int($0) },
                  pveAI: pve?.shortName, bots: b.bots.filter { !Self.pveAIs.contains($0.shortName) }.count,
                  startedAt: b.startedAt, touchBlock: b.touchBlock)
    }

    public static let pveAIs: Set<String> = ["RaptorsAI", "ScavengersAI"]
}

public enum ChatTarget: Codable, Sendable, Hashable {
    /// The battle's own chat; lines starting with "!" are autohost commands.
    case battle(BattleID)
    /// A named channel ("main", "newbies").
    case channel(String)
    case direct(UserID)
    case party(String)
}

public struct ChatMessage: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var target: ChatTarget
    public var from: User
    public var text: String
    public var at: Date
    /// "/me" style (Spring protocol: SAYEX).
    public var isAction: Bool
    /// From the lobby or autohost itself ("alex joined").
    public var isSystem: Bool
}

public struct Friend: Codable, Sendable, Hashable, Identifiable {
    public enum Status: String, Codable, Sendable { case friend, requestSent, requestReceived }
    public var user: User
    public var status: Status
    public var id: UserID { user.id }
}

/// A group that queues and joins battles together (Teiserver and Tachyon parties).
public struct Party: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var leader: UserID
    public var members: [User]
    public var invited: [User]
}

public struct Invite: Codable, Sendable, Hashable, Identifiable {
    public enum Target: Codable, Sendable, Hashable { case battle(BattleID), party(String) }
    public var id: String
    public var from: User
    public var target: Target
    /// Battle title or "alex's party", for the invite banner.
    public var title: String
    public var at: Date
    /// The party leader went into this battle and asks the party to follow.
    public var follow: Bool = false
    /// A second line for the banner: "Comet Catcher, 5 of 6".
    public var detail: String? = nil
}

/// What a phone needs to join the started game: the app turns this into an EngineLaunch.
/// Spring protocol: the battle's IP and port, and the script password the lobby assigned.
public struct GameLaunch: Codable, Sendable, Hashable {
    public var host: String
    public var port: Int
    public var playerName: String
    public var scriptPassword: String?
    public var spectator: Bool
    public init(host: String, port: Int, playerName: String, scriptPassword: String? = nil, spectator: Bool = false) {
        self.host = host; self.port = port; self.playerName = playerName
        self.scriptPassword = scriptPassword; self.spectator = spectator
    }
}

public enum ConnectionState: Sendable, Hashable { case signedOut, connecting, online, offline(String) }

public enum LobbyEvent: Sendable {
    case connection(ConnectionState)
    case battles([BattleSummary])
    /// The battle the player is in changed: users, bots, status, map, options, boxes.
    case battle(Battle)
    /// The player is no longer in a battle: left, kicked, or the autohost closed it.
    case leftBattle(reason: String)
    case chat(ChatMessage)
    case friends([Friend])
    /// Everyone the server knows (bots left out), with presence; sent when anyone's changes.
    case people([User])
    case party(Party?)
    case invite(Invite)
    case inviteGone(id: String)
    /// The battle's game is running: join it.
    case gameStarting(GameLaunch)
    /// The name was signed in on another device (newest sign-in wins). The backend has
    /// stopped reconnecting; signing in again takes the name back.
    case signedInElsewhere(device: String)
    /// BAR's lobby put the sign-in in its login queue; it finishes by itself.
    case loginQueued
    /// BAR's lobby wants the code from its verification email before the first sign-in,
    /// with the agreement text to show. Answer with `SpringLobby.confirmAgreement(code:)`.
    case emailCodeNeeded(agreement: String)
    /// Someone in our room called a vote (BAR: SPADS's "<name> called a vote for command
    /// ..."); the vote itself shows in `Battle.vote`.
    case voteStarted(command: String, by: UserID)
}

public enum LobbyError: Error, Sendable, Equatable, CustomStringConvertible {
    case notSignedIn, notInBattle, notBoss, noSuchBattle, battleFull, battleLocked, wrongPassword
    case noSuchUser, noSuchInvite, badName, notReady([String]), unsynced([String]), refused(String)
    /// The server refused the sign-in (DENIED) and will not be asked again by itself.
    case denied(String)
    /// The account needs the code from BAR's verification email.
    case emailCodeNeeded
    /// The ask went to a vote of the room's players instead of being done (BAR's SPADS
    /// opens one when others are in the room), with SPADS's words for the command.
    case voteStarted(String)
    public var description: String {
        switch self {
        case .notSignedIn: return "Not signed in"
        case .notInBattle: return "Not in a battle"
        case .notBoss: return "Only the battle's boss can do that"
        case .noSuchBattle: return "That battle is gone"
        case .battleFull: return "The battle is full"
        case .battleLocked: return "The battle is locked"
        case .wrongPassword: return "Wrong password"
        case .noSuchUser: return "No such player"
        case .noSuchInvite: return "That invite is gone"
        case .badName: return LocalLobby.nameRule
        case .notReady(let names): return "Not ready: " + names.joined(separator: ", ")
        case .unsynced(let names): return "Missing the game or map: " + names.joined(separator: ", ")
        case .refused(let why): return why
        case .denied(let why): return "Sign-in refused: \(why)"
        case .emailCodeNeeded: return "Enter the code BAR emailed you"
        case .voteStarted(let what): return "Vote started: \(what)"
        }
    }
}

/// The lobby backend, as the screens use it. Every call is async and may throw a
/// LobbyError; state changes, the player's own included, also arrive as events, so a
/// screen can draw from events alone.
public protocol LobbyService: AnyObject, Sendable {
    /// Events from now on. Each call returns a new stream; several screens may listen.
    func events() -> AsyncStream<LobbyEvent>

    // Account. `password` may be empty where the backend has no passwords.
    func signIn(name: String, password: String) async throws -> User
    func signOut() async
    var me: User? { get async }
    /// Change the signed in name. The old name is free for anyone afterwards; the
    /// session signs in again as the new one.
    func rename(to name: String) async throws -> User

    // Battles
    func battles() async throws -> [BattleSummary]
    /// Rooms left out of `battles()` because the phone cannot run them (BAR: another engine).
    var hiddenRooms: Int { get async }
    /// Asks for an autohost to open a battle for us and make us its boss (BAR: a free
    /// SPADS room taken with !boss; our own host: bar-host).
    func hostBattle(title: String, password: String?) async throws -> Battle
    func joinBattle(_ id: BattleID, password: String?) async throws -> Battle
    func leaveBattle() async throws
    func setMyStatus(_ status: BattleStatus, colour: TeamColour?) async throws
    func addBot(shortName: String, version: String?, options: [String: String], status: BattleStatus) async throws -> BattleBot
    func updateBot(_ bot: BattleBot) async throws
    func removeBot(name: String) async throws

    // Asks to the autohost (SPADS: !map, !bset, !addbox, !force, !kick, !start).
    // Boss only, or a vote where the autohost runs one.
    func setMap(_ map: String) async throws
    func setModOptions(_ options: [String: String]) async throws
    func setStartBox(_ box: StartBox?, allyTeam: Int) async throws
    /// Move another user's or bot's team or ally team, or make a user spectate.
    func force(_ name: String, status: BattleStatus) async throws
    func kick(_ name: String) async throws
    /// Every player must be ready and synced; ends with gameStarting to everyone.
    /// Throws notReady or unsynced naming who holds it up.
    func start() async throws
    /// Starts with whoever is not ready or synced (SPADS: !forcestart). Boss only.
    func forceStart() async throws
    /// Hands the boss role to someone in the room, or (nil) leaves the room with no boss
    /// (SPADS: !boss <name>, !unboss). Boss only, or anyone while there is no boss.
    func setBoss(_ user: UserID?) async throws
    /// A player who is not boss asks the room to start (SPADS: !cv start, or !cv forcestart
    /// with `force`). The vote shows in `Battle.vote`; passing it starts the game.
    func callStartVote(force: Bool) async throws
    /// Yes or no on the room's open vote (SPADS: !vote y | n).
    func vote(_ yes: Bool) async throws
    /// Into the room's running game, as Chobby's Rejoin: anyone in the room while it
    /// runs. The autohost adds us with our script password (SPADS: /adduser), so a player
    /// of that game takes their seat back and anyone else spectates.
    func rejoinGame() async throws

    // Chat
    func say(_ text: String, to target: ChatTarget) async throws
    func history(_ target: ChatTarget) async throws -> [ChatMessage]
    func joinChannel(_ name: String) async throws
    func leaveChannel(_ name: String) async throws

    // Friends
    func friends() async throws -> [Friend]
    /// Everyone the server knows, online or not, bots left out. On our server that is
    /// everyone who has connected through the tailnet; adding a friend picks from these.
    func people() async throws -> [User]
    func addFriend(name: String) async throws
    func answerFriend(_ id: UserID, accept: Bool) async throws
    func removeFriend(_ id: UserID) async throws

    // Parties and invites
    /// False where the server has no parties (our own lobby, BAR's): screens hide party actions.
    var hasParties: Bool { get }
    /// False where the server has no room invites (BAR's): screens hide Invite in a room.
    var hasRoomInvites: Bool { get }
    /// False where the server does not say which room other users are in or whether they
    /// are playing (BAR to an honest client): screens show such friends as just online.
    var knowsWhereUsersAre: Bool { get }
    func createParty() async throws -> Party
    func leaveParty() async throws
    func invite(_ user: UserID, to target: Invite.Target) async throws
    /// Accepting a battle invite joins the battle; a party invite joins the party.
    func answerInvite(_ id: String, accept: Bool) async throws

    /// Sends our battle status again if the room's game and map are now on the phone (or
    /// no longer are), so the room's sync mark follows. Not in a room: nothing.
    func refreshSync() async
}

public extension LobbyService {
    /// A backend without votes: only the boss starts.
    func callStartVote(force: Bool) async throws { throw LobbyError.notBoss }
    func vote(_ yes: Bool) async throws { throw LobbyError.refused("No vote is running") }
    func rejoinGame() async throws { throw LobbyError.refused("No game to rejoin") }
    var hiddenRooms: Int { get async { 0 } }
    /// A backend whose sync bit never changes.
    func refreshSync() async {}

    /// A backend without renames: sign out and in again with the new name.
    func rename(to name: String) async throws -> User {
        await signOut()
        return try await signIn(name: name, password: "")
    }

    /// A backend without a user list offers the friends it knows of.
    func people() async throws -> [User] { try await friends().map(\.user) }

    /// Invites someone to our party, making one first when we have none.
    func inviteToParty(_ user: UserID) async throws {
        let p = try await createParty()
        try await invite(user, to: .party(p.id))
    }
}
