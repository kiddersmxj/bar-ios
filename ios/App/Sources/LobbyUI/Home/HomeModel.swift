import BarLobby
import Foundation
import Observation

/// What Home and Rooms need from the app. The shell builds one; previews and tests
/// build their own.
struct HomeEnvironment {
    var service: LobbyService
    /// nil until loaded, or when the content host is out of reach.
    var gameData: () async -> GameData?
    var mode: LobbyServerMode = .own
    /// "our server".
    var serverName: String
    /// This phone's launch quality tier ("low", "medium", "high"; quality.md), for the
    /// slowest-player warning.
    var tier: String
    /// Opens the room screen for a battle the player is in (the room agent's screen).
    var openRoom: @MainActor (Battle) -> Void = { _ in }
    var openSettings: @MainActor () -> Void = {}
    var openFriends: @MainActor () -> Void = {}
    /// A short line over the screen (LobbyApp.say).
    var say: @MainActor (String) -> Void = { _ in }
}

/// Quick skirmish game types, as Chobby lists them (luamenu/images/skirmish/gametype).
enum QuickGame: String, CaseIterable, Identifiable, Sendable {
    case oneVsOne, twoVsTwo, threeVsThree, raptors, scavengers
    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneVsOne: "1v1"; case .twoVsTwo: "2v2"; case .threeVsThree: "3v3"
        case .raptors: "Raptors"; case .scavengers: "Scavengers"
        }
    }
    var subtitle: String {
        switch self {
        case .oneVsOne: "vs BARb"
        case .twoVsTwo: "with a BARb ally"
        case .threeVsThree: "with two BARb allies"
        case .raptors: "survive the swarm"
        case .scavengers: "hold off the scavs"
        }
    }
    /// Players a side; PvE games put the AI alone on the other side.
    var perSide: Int {
        switch self { case .oneVsOne, .raptors, .scavengers: 1; case .twoVsTwo: 2; case .threeVsThree: 3 }
    }
    var pve: RoomPvE? {
        switch self { case .raptors: .raptors; case .scavengers: .scavengers; default: nil }
    }
}

/// Chobby's five skirmish difficulties, mapped onto BARb profiles and the PvE
/// difficulty options. Beginner is BARb's easy profile with a 25% bonus for the player.
enum QuickDifficulty: Int, CaseIterable, Identifiable, Sendable {
    case beginner, easy, medium, hard, expert
    var id: Int { rawValue }
    var title: String { ["Beginner", "Easy", "Medium", "Hard", "Expert"][rawValue] }
    var barbProfile: String { ["easy", "easy", "medium", "hard", "hard_aggressive"][rawValue] }
    var playerBonus: Int { self == .beginner ? 25 : 0 }
    /// raptor_difficulty and scav_difficulty keys.
    var pveDifficulty: String { ["veryeasy", "easy", "normal", "hard", "veryhard"][rawValue] }
}

@MainActor @Observable
final class HomeModel {
    let env: HomeEnvironment

    private(set) var connection: ConnectionState = .connecting
    private(set) var me: User?
    private(set) var rooms: [Room] = []
    private(set) var friends: [Friend] = []
    private(set) var people: [User] = []
    private(set) var party: Party?
    private(set) var gameData: GameData?
    /// The room the player is in, as the lobby last sent it.
    private(set) var current: Battle?
    /// A line for the banner when something failed.
    var error: String?
    /// Busy on a quick game or room creation: the buttons grey out.
    private(set) var busy: String?

    var difficulty: QuickDifficulty {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: "BarQuickDifficulty") }
    }
    var filter: RoomFilter
    /// The Create room sheet is up (Home and Rooms share it).
    var showCreate = false

    private var extrasByRoom: [BattleID: RoomExtras] = [:]
    private var listening: Task<Void, Never>?

    init(env: HomeEnvironment) {
        self.env = env
        difficulty = QuickDifficulty(rawValue: UserDefaults.standard.integer(forKey: "BarQuickDifficulty")) ?? .medium
        if UserDefaults.standard.object(forKey: "BarQuickDifficulty") == nil { difficulty = .medium }
        var f = RoomFilter()
        f.fitsPhone = env.mode.defaultFitsPhone
        filter = f
    }

    // MARK: Feed

    func start() {
        guard listening == nil else { return }
        let stream = env.service.events()
        listening = Task { [weak self] in
            for await e in stream { self?.apply(e) }
        }
        Task {
            me = await env.service.me
            if me != nil { connection = .online }
            await refresh()
            gameData = await env.gameData()
        }
    }

    func stop() { listening?.cancel(); listening = nil }

    func refresh() async {
        do {
            setRooms(try await env.service.battles())
            friends = try await env.service.friends()
            people = try await env.service.people()
        } catch { self.error = "\(error)" }
    }

    private func apply(_ e: LobbyEvent) {
        switch e {
        case .connection(let c): connection = c
        case .battles(let s): setRooms(s)
        case .battle(let b):
            current = b
            let friendIDs = Set(friends.filter { $0.status == .friend }.map(\.id))
            let names = Dictionary(b.users.map { ($0.id, $0.user.name) }, uniquingKeysWith: { a, _ in a })
            extrasByRoom[b.id] = RoomExtras(b, userName: { names[$0] ?? (self.me?.id == $0 ? self.me?.name : nil) },
                                            friends: friendIDs)
            rooms = rooms.map { var r = $0; if r.id == b.id { r.extras = extrasByRoom[b.id]! }; return r }
        case .leftBattle: current = nil
        case .friends(let f): friends = f
        case .people(let p): people = p
        case .party(let p): party = p
        default: break
        }
    }

    private func setRooms(_ s: [BattleSummary]) {
        rooms = s.map { Room(summary: $0, extras: extrasByRoom[$0.id] ?? RoomExtras()) }
    }

    // MARK: What the screens show

    var serverLine: String {
        switch connection {
        case .online:
            let n = people.filter(\.online).count
            return n > 0 ? "\(env.serverName), \(n) online" : env.serverName
        case .connecting: return "Connecting to \(env.serverName)"
        case .signedOut: return "Signed out"
        case .offline(let why): return why
        }
    }

    /// Friends who are connected, in a room first, then playing, in the lobby, away.
    var friendsOnline: [Friend] {
        friends.filter { $0.status == .friend && $0.user.online }
            .sorted { (presenceOrder($0.user), $0.user.name) < (presenceOrder($1.user), $1.user.name) }
    }
    var friendRequests: Int { friends.filter { $0.status == .requestReceived }.count }

    private func presenceOrder(_ u: User) -> Int {
        if u.battleID != nil && !u.inGame { return 0 }
        if u.inGame { return 1 }
        return u.away ? 3 : 2
    }

    var phoneMaps: Set<String>? { gameData.map { Set($0.playableMaps.map(\.name)) } }

    func map(named name: String) -> GameMap? { gameData?.maps.maps.first { $0.name == name } }
    func thumbURL(for mapName: String) -> URL? {
        guard let d = gameData, let m = map(named: mapName) else { return nil }
        return d.url(m.images.thumb)
    }

    var filteredRooms: [Room] {
        filter.sorted(rooms.filter { filter.matches($0, phoneMaps: phoneMaps) })
    }
    /// Home's short list: open rooms first, at most three.
    var homeRooms: [Room] { Array(RoomFilter().sorted(rooms).prefix(3)) }

    /// nil when this phone keeps the room at full speed; else why it may not.
    func paceWarning(_ r: Room) -> String? {
        Pace.warning(for: r, tier: env.tier, map: map(named: r.summary.map))
    }

    // MARK: Actions

    /// Join as a player when there is room, else spectate; running games are watched.
    func join(_ r: Room, password: String? = nil) async {
        await run("Joining \(r.summary.title)") {
            let b = try await self.env.service.joinBattle(r.id, password: password)
            if r.joinAs == .spectator, b.user(self.me?.id ?? "")?.status.isPlayer == true {
                try await self.env.service.setMyStatus(.spectator, colour: nil)
            }
            self.env.openRoom(b)
        }
    }

    enum RoomAccess: Hashable { case open, password(String) }

    /// Create room (lobby-design.md, Flows, Custom room): on our server, take an empty
    /// autohost room and claim it with !boss; when every room is taken, ask the lobby for
    /// one (hostBattle). Not offered on BAR's official server.
    func createRoom(title: String, access: RoomAccess) async {
        guard env.mode.canCreateRooms else { error = "Rooms are created by BAR's autohosts here. Join one."; return }
        await run("Creating \(title)") {
            let svc = self.env.service
            let pw: String? = { if case .password(let p) = access { return p }; return nil }()
            let empty = try await svc.battles().filter { $0.players == 0 && $0.spectators == 0 && !$0.inGame && !$0.locked && !$0.passworded }
                .min { $0.id < $1.id }
            var b: Battle
            if let empty {
                b = try await svc.joinBattle(empty.id, password: nil)
                try await svc.say("!boss", to: .battle(b.id))
                if let pw, !pw.isEmpty { try await svc.say("!password \(pw)", to: .battle(b.id)) }
            } else {
                b = try await svc.hostBattle(title: title, password: pw)
            }
            self.env.openRoom(b)
        }
    }

    /// One tap: a private room with BARb (or a PvE AI) at the chosen difficulty on a small
    /// map, started at once. `open` stops before starting and opens the room instead.
    func quickPlay(_ g: QuickGame, open: Bool = false) async {
        guard env.mode.canQuickPlay else { error = "Quick games run on our server only"; return }
        let d = difficulty
        await run("Starting \(g.title)") {
            let svc = self.env.service
            let name = self.me?.name ?? "me"
            var b = try await svc.hostBattle(title: "\(name) \(g.title) \(d.title.lowercased())", password: UUID().uuidString.prefix(8).lowercased())
            if let m = self.quickMap(for: g), m.name != b.map { try await svc.setMap(m.name) }
            try await svc.setMyStatus(BattleStatus(ready: true, allyTeam: 0, handicap: d.playerBonus), colour: nil)
            if let pve = g.pve {
                let ai = pve == .raptors ? "RaptorsAI" : "ScavengersAI"
                _ = try await svc.addBot(shortName: ai, version: nil, options: [:],
                                         status: BattleStatus(ready: true, team: 1, allyTeam: 1))
                try await svc.setModOptions([pve == .raptors ? "raptor_difficulty" : "scav_difficulty": d.pveDifficulty])
            } else {
                var team = 1
                for ally in 0..<2 {
                    let count = ally == 0 ? g.perSide - 1 : g.perSide
                    for _ in 0..<count {
                        _ = try await svc.addBot(shortName: "BARb", version: "stable", options: ["profile": d.barbProfile],
                                                 status: BattleStatus(ready: true, team: team, allyTeam: ally))
                        team += 1
                    }
                }
            }
            if let latest = self.current, latest.id == b.id { b = latest }
            if open { self.env.openRoom(b) } else { try await svc.start() }
        }
    }

    /// The smallest phone map with start positions for everyone.
    func quickMap(for g: QuickGame) -> GameMap? {
        let need = g.pve == nil ? g.perSide * 2 : 1
        return gameData?.playableMaps.filter { $0.maxPlayers >= need }
            .min { $0.size.x * $0.size.z < $1.size.x * $1.size.z }
    }

    func invite(_ f: Friend) async {
        await run(nil) {
            let svc = self.env.service
            if let b = self.current { try await svc.invite(f.id, to: .battle(b.id)); return }
            let p: Party
            if let party = self.party { p = party } else { p = try await svc.createParty() }
            try await svc.invite(f.id, to: .party(p.id))
        }
    }

    func joinFriend(_ f: Friend) async {
        guard let id = f.user.battleID, let r = rooms.first(where: { $0.id == id }) else { return }
        await join(r)
    }

    private func run(_ what: String?, _ body: @escaping () async throws -> Void) async {
        guard busy == nil else { return }
        busy = what ?? ""
        defer { busy = nil }
        do { try await body() } catch {
            let line = (error as? LobbyError)?.description ?? error.localizedDescription
            self.error = line
            env.say(line)
        }
    }
}
