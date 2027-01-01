import BarLobby
import Foundation
import Observation
import UIKit

/// The lobby app's state outside any one screen: launch phase, tabs, pages over the
/// tabs, the player, deep links waiting for the launch to finish, and the hand-off to the
/// game. One per process; the screens get it with `@Environment(LobbyApp.self)`.
/// docs/lobby.md.
@MainActor @Observable
final class LobbyApp {
    static let shared = LobbyApp()
    /// Goes up when BAR's art arrives (LaunchFlow), which redraws every screen.
    var artVersion = 0

    /// The lobby for `Settings.lobbyServer`; a new one when Settings switches server.
    @ObservationIgnored private(set) var service: LobbyService = Lobby.makeService()
    /// Counts service switches, so the old service's event loop stops.
    @ObservationIgnored private var serviceGeneration = 0
    let launch = LaunchFlow()

    /// `offline`: no server, the content on the phone: the skirmish screen is home
    /// (docs/content.md).
    enum Phase: Equatable { case launching, lobby, offline }
    var phase: Phase = .launching
    var tab: LobbyTab = .play
    /// Full screen pages over the tabs (room, its map picker and options, settings), last on top.
    var pages: [LobbyPage] = []
    /// The signed in player.
    var me: User?
    /// The battle the player is in, as the last event drew it.
    var battle: Battle?
    /// Counts on the tab bar (unread chat, invites).
    var badges: [LobbyTab: Int] = [:]
    /// A short line shown over the screen for a few seconds (errors, "Invite sent").
    var notice: String?
    /// The last game's engine exit code, set when the game screen hands back.
    var gameEnded: Int32?
    /// The Chat tab's open conversation (openChat sets it).
    var chatSelection: ChatTarget?
    /// A push or link that arrived before the lobby was up.
    private var pendingLink: DeepLink?
    /// Set from Join until the engine screen is up, so a second gameStarting is ignored.
    private var launching = false

    /// This phone's launch tier for the screens' speed warnings (quality.md).
    var tier: String { (Quality.choice ?? Quality.autoTier()).rawValue }

    // MARK: Screen models (Home and Rooms; Friends, Chat, party, invites; the room)

    @ObservationIgnored lazy var social: SocialModel = makeSocial()

    private func makeSocial() -> SocialModel {
        SocialModel(env: SocialEnvironment(
            service: service,
            openRoom: { [weak self] b in self?.openRoom(b) },
            openChat: { [weak self] t in self?.openChat(t) },
            appActive: { [weak self] in
                UIApplication.shared.applicationState == .active && !GameSession.shared.inGame && self?.phase == .lobby
            }))
    }

    @ObservationIgnored lazy var home: HomeModel = makeHome()

    private func makeHome() -> HomeModel {
        HomeModel(env: HomeEnvironment(
            service: service,
            gameData: { await Lobby.loadGameData() },
            mode: Settings.lobbyServer,
            serverName: Settings.lobbyServer.serverName,
            tier: tier,
            openRoom: { [weak self] b in self?.openRoom(b) },
            watchRoom: { [weak self] b in
                self?.openRoom(b)
                self?.room?.watchWhenReady()
            },
            openSettings: { [weak self] in self?.open(.settings) },
            openFriends: { [weak self] in self?.pages.removeAll(); self?.tab = .friends },
            openSkirmish: { [weak self] in self?.open(.skirmish) },
            say: { [weak self] t in self?.say(t) }))
    }

    /// Skirmish against BARb on the phone, online (a page) and offline (home).
    @ObservationIgnored lazy var skirmish: SkirmishModel = {
        let m = SkirmishModel()
        m.play = { [weak self] s in self?.playOffline(s) }
        return m
    }()

    /// The room screen's model, made when a room opens.
    var room: RoomModel?

    private func roomModel(_ b: Battle) -> RoomModel {
        if let r = room, r.battle.id == b.id { return r }
        room?.stop()
        let r = RoomModel(env: RoomEnvironment(
            service: service,
            gameData: { await Lobby.loadGameData() },
            tier: tier,
            onLeave: { [weak self] why in
                self?.closeRoom()
                if !why.isEmpty { self?.say(why) }
            },
            onGameStarting: { [weak self] g in self?.play(g) },
            openChat: { [weak self] t in self?.openChat(t) },
            hasMap: { MapFiles.shared.has($0) },
            downloadMap: { m, p in try await MapFiles.shared.download(m, progress: p) },
            official: Settings.lobbyServer == .official ? OfficialRoomFiles(
                missing: { map, game in OfficialFiles.shared.missing(map: map, game: game) },
                download: { map, game, p in try await OfficialFiles.shared.download(map: map, game: game, progress: p) },
                describe: { OfficialFiles.plainWords($0) }) : nil,
            textures: PhoneTextures.shared.needed ? RoomTextures(
                ready: { await PhoneTextures.shared.ready(map: $0) },
                prepare: { await PhoneTextures.shared.prepare(map: $0) }) : nil), battle: b)
        room = r
        return r
    }

    func openChat(_ t: ChatTarget) {
        // The room's own chat lives inside the room (Room | Chat), so the room stays open.
        if case .battle(let id) = t, let r = room, r.battle.id == id {
            openRoom(r.battle)
            pages.removeAll { !$0.isRoomPage }
            r.chatShown(true)
            return
        }
        pages.removeAll()
        chatSelection = t
        tab = .chat
    }
    private var listening = false
    weak var host: LobbyRootViewController?

    // MARK: Navigation

    func open(_ page: LobbyPage) {
        if pages.last != page { pages.append(page) }
    }

    func back() { _ = pages.popLast() }

    func openRoom(_ b: Battle) {
        battle = b
        _ = roomModel(b)
        pages.removeAll { if case .room = $0 { return true }; return false }
        pages.insert(.room(b.id), at: 0)
    }

    func closeRoom() {
        pages.removeAll { $0.isRoomPage }
        room?.stop()
        room = nil
    }

    func say(_ text: String) {
        notice = text
        let shown = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.notice == shown { self?.notice = nil }
        }
    }

    func show(_ error: Error) {
        say((error as? LobbyError)?.description ?? error.localizedDescription)
    }

    // MARK: Server

    /// Settings' server switch, or the launch window's Change server: sign out of the
    /// old lobby, make the new one, and run the launch steps against it.
    func switchServer(to mode: LobbyServerMode) {
        Settings.lobbyServer = mode
        let old = service
        Task { await old.signOut() }
        home.stop()
        social.stop()
        closeRoom()
        pages.removeAll()
        battle = nil
        me = nil
        badges = [:]
        tab = .play
        serviceGeneration += 1
        listening = false
        service = Lobby.makeService()
        home = makeHome()
        social = makeSocial()
        AppLog.write("lobby: server now \(mode.serverName)")
        phase = .launching
        launch.serverSwitched()
    }

    // MARK: Launch done

    /// The launch steps passed: start listening, go to Home, run a waiting deep link.
    func enterLobby(me: User) {
        self.me = me
        listen()
        home.start()
        phase = .lobby
        // Invites arrive as pushes, so ask for alerts here: the join screen that used to
        // ask is hidden now. -BarAskNotifications NO still skips it (test runs).
        GameSession.askForNotifications()
        if let l = pendingLink {
            pendingLink = nil
            handle(l)
        }
        runTestSteps()
    }

    /// No server, but the game is on the phone: the offline home (docs/content.md).
    func enterOffline() {
        pages.removeAll()
        phase = .offline
        // Offline only, the launch steps never ran: convert what is on the phone.
        PhoneTextures.shared.start()
        runTestSteps()
    }

    /// The offline home's Go online: the launch steps again, content sync included.
    func goOnline() {
        AppLog.write("offline: trying online again")
        phase = .launching
        launch.retryOnline()
    }

    /// Test hook, as the Simulator takes no taps: `-BarTestSteps "5:room-2,25:ready"` runs
    /// each action that many seconds after `-BarTestEpoch` (Unix seconds; default now),
    /// so two Simulators act on one clock. Actions are the bar://test ones, plus
    /// `room-<id>` (join), `tab-<name>` (a tab, as tapping it), `create` (the Create room
    /// sheet), `create-go` (its Create button), `fits-phone` (the Fits a phone chip) and
    /// `watch-<id>` (the rooms list's Watch on that room).
    private func runTestSteps() {
        guard let steps = UserDefaults.standard.string(forKey: "BarTestSteps") else { return }
        let epoch = UserDefaults.standard.double(forKey: "BarTestEpoch")
        let zero = epoch > 0 ? Date(timeIntervalSince1970: epoch) : Date()
        for step in steps.split(separator: ",") {
            let p = step.split(separator: ":", maxSplits: 1).map(String.init)
            guard p.count == 2, let t = Double(p[0]) else { continue }
            let a = p[1]
            Task { [weak self] in
                let wait = zero.addingTimeInterval(t).timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
                AppLog.write("test step \(a)")
                if a == "skirmish" { self?.open(.skirmish); return }
                if a == "skirmish-start" { self?.skirmish.start(); return }
                if a == "create" { self?.home.showCreate = true; return }
                if a == "fits-phone" { self?.home.filter.fitsPhone.toggle(); return }
                if a == "create-go", let home = self?.home {
                    home.showCreate = false
                    await home.createRoom(title: "\(home.me?.name ?? "My")'s room", access: .open)
                    return
                }
                if a.hasPrefix("watch-"), let id = Int(a.dropFirst(6)), let home = self?.home,
                   let r = home.rooms.first(where: { $0.id == id }) {
                    await home.join(r)
                    return
                }
                if a.hasPrefix("room-"), let id = Int(a.dropFirst(5)) { self?.handle(.room(id)) }
                else if a.hasPrefix("tab-"), let t = LobbyTab.allCases.first(where: { $0.rawValue.lowercased() == a.dropFirst(4) }) {
                    self?.handle(.tab(t))
                } else { self?.handle(.test(a)) }
            }
        }
    }

    private func listen() {
        guard !listening else { return }
        listening = true
        let stream = service.events()
        let generation = serviceGeneration
        Task { [weak self] in
            for await e in stream {
                guard let self, self.serviceGeneration == generation else { return }
                self.apply(e)
            }
        }
    }

    private func apply(_ e: LobbyEvent) {
        switch e {
        case .battle(let b):
            let was = battle?.id
            battle = b
            // Joined from somewhere other than a screen (an invite, a deep link): show it.
            if was != b.id, !pages.contains(where: { $0.isRoomPage }) { openRoom(b) }
        case .leftBattle(let reason):
            battle = nil
            closeRoom()
            if !reason.isEmpty { say(reason) }
        case .gameStarting(let g):
            play(g)
        case .connection(.offline(let why)):
            say("Lost the lobby: \(why)")
        case .connection(.online):
            if phase == .lobby, let l = pendingLink {
                pendingLink = nil
                handle(l)
            }
        case .signedInElsewhere(let device):
            // Back to the launch window: Signed in on <device>, Sign in here.
            closeRoom()
            pages.removeAll()
            battle = nil
            launch.signedInElsewhere(device)
            phase = .launching
        default:
            break
        }
    }

    // MARK: Deep links and invites

    /// A tapped push, a notification action or a bar:// link. Waits for the launch steps.
    func handle(_ link: DeepLink) {
        AppLog.write("deep link \(link)")
        guard phase == .lobby else {
            // A Decline needs no lobby screen: answer it as soon as the lobby is signed in.
            pendingLink = link
            return
        }
        Task {
            do {
                switch link {
                case .tab(let t):
                    pages.removeAll()
                    tab = t
                case .settings:
                    open(.settings)
                case .room(let id):
                    if battle?.id == id, let b = battle { openRoom(b); return }
                    if battle != nil { try await service.leaveBattle() }
                    openRoom(try await service.joinBattle(id, password: nil))
                case .invite(let id, let accept, let room):
                    if accept, let room, !social.invites.contains(where: { $0.id == id }) {
                        // The lobby forgot the invite (signed in again since): join its room.
                        if battle?.id == room, let b = battle { openRoom(b); return }
                        if battle != nil { try await service.leaveBattle() }
                        openRoom(try await service.joinBattle(room, password: nil))
                        return
                    }
                    // The social model answers and, on Join, opens the room (openRoom).
                    await social.answer(inviteID: id, accept: accept)
                case .test(let a):
                    guard let r = room else { return }
                    switch a {
                    case "ready": await r.toggleReady()
                    case "start": await r.start()
                    case "rejoin": await r.rejoinGame()
                    case "watch": r.watchWhenReady()
                    case "vote": await r.callStartVote()
                    case "yes": await r.vote(true)
                    case "no": await r.vote(false)
                    case "chat": openChat(.battle(r.battle.id))
                    case "room": openRoom(r.battle); r.chatShown(false)
                    case "download": r.downloadContent()
                    case "cancel": r.cancelContent()
                    case _ where a.hasPrefix("map="): await r.setMap(named: String(a.dropFirst(4)))
                    default: break
                    }
                }
            } catch LobbyError.notSignedIn {
                // iOS closed the lobby line while the app was away (a tapped invite wakes
                // it signed out). The client signs in again by itself: run the link then.
                AppLog.write("deep link \(link) waits for the lobby to sign in again")
                pendingLink = link
            } catch {
                show(error)
            }
        }
    }

    // MARK: Game

    /// The room's game is running: rotate and start the engine.
    func play(_ g: GameLaunch) {
        // One game at a time; after it, the next start plays again (docs/building.md).
        guard !launching, !EngineHost.shared.running else { return }
        AppLog.write("lobby: game starting on \(g.host):\(g.port) as \(g.playerName)\(g.spectator ? ", spectator" : "")")
        launching = true
        host?.startGame(EngineLaunch(g))
    }

    /// A skirmish on this phone: the engine hosts it and runs BARb (docs/content.md).
    func playOffline(_ s: Skirmish) {
        guard !launching, !EngineHost.shared.running else { return }
        launching = true
        host?.startGame(EngineLaunch(host: "127.0.0.1", port: 0, playerName: s.playerName, skirmish: s))
    }

    /// The engine has returned: the lobby is back and the next game may start.
    func gameOver(_ code: Int32) {
        gameEnded = code
        launching = false
    }
}

/// Pages that cover the tabs.
enum LobbyPage: Hashable {
    case room(BattleID)
    case maps
    case options
    case settings
    case skirmish

    var isRoomPage: Bool {
        switch self {
        case .room, .maps, .options: return true
        case .settings, .skirmish: return false
        }
    }
}

/// Where a push or link asks the app to go.
enum DeepLink: Equatable, CustomStringConvertible {
    case room(BattleID)
    /// Answer an invite; on Join the room opens once the lobby puts us in it.
    case invite(id: String, accept: Bool, room: BattleID?)
    case tab(LobbyTab)
    case settings
    /// Test hook, only with `-BarTestLinks YES`: a room button pressed from outside
    /// (`xcrun simctl openurl <sim> bar://test/ready`), as the Simulator takes no taps.
    case test(String)

    /// bar://room/<battle id>, bar://invite/<invite id>[?decline=1], bar://play, bar://rooms,
    /// bar://friends, bar://chat, bar://settings.
    init?(url: URL) {
        guard url.scheme == "bar", let host = url.host else { return nil }
        let arg = url.pathComponents.dropFirst().first
        switch host {
        case "room":
            guard let a = arg, let id = Int(a) else { return nil }
            self = .room(id)
        case "invite":
            guard let a = arg, !a.isEmpty, a.count <= 64 else { return nil }
            let decline = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.contains { $0.name == "decline" && $0.value == "1" } ?? false
            self = .invite(id: a, accept: !decline, room: nil)
        case "settings":
            self = .settings
        case "test":
            guard UserDefaults.standard.bool(forKey: "BarTestLinks"), let a = arg else { return nil }
            self = .test(a)
        default:
            guard let t = LobbyTab.allCases.first(where: { $0.rawValue.lowercased() == host }) else { return nil }
            self = .tab(t)
        }
    }

    var description: String {
        switch self {
        case .room(let id): return "room \(id)"
        case .invite(let id, let a, let r): return "invite \(id) \(a ? "join" : "decline")\(r.map { " room \($0)" } ?? "")"
        case .tab(let t): return "tab \(t.rawValue)"
        case .settings: return "settings"
        case .test(let a): return "test \(a)"
        }
    }
}
