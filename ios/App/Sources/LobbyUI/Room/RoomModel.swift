import BarContent
import BarLobby
import Foundation
import Observation
import UIKit

/// What the room screens need from the app. The shell builds one; the harness builds its
/// own (docs/lobby-design.md, Implementation notes).
struct RoomEnvironment {
    var service: LobbyService
    /// nil until loaded, or when the content host is out of reach.
    var gameData: () async -> GameData?
    /// This phone's launch quality tier ("low", "medium", "high"; quality.md).
    var tier: String
    /// The player left the room, or was removed from it: back to Home.
    var onLeave: @MainActor (String) -> Void = { _ in }
    /// The game is starting: hand it to the engine (EngineLaunch(GameLaunch)).
    var onGameStarting: @MainActor (GameLaunch) -> Void = { _ in }
    /// Opens the Chat tab on a conversation (the room's, or a direct one).
    var openChat: @MainActor (ChatTarget) -> Void = { _ in }
    /// Whether the map's archive is on the phone, and fetching it (Map download).
    var hasMap: (GameMap) -> Bool = { _ in true }
    var downloadMap: (GameMap, @escaping @Sendable (Double) -> Void) async throws -> Void = { _, _ in }
    /// BAR's rooms: the room's exact game and map from BAR's mirrors in place of the
    /// own server map download (BAR room download). nil on our server.
    var official: OfficialRoomFiles?
    /// A phone without BC: the room's map and BAR converted to ASTC before Ready
    /// (PhoneTextures). nil when the phone samples BC.
    var textures: RoomTextures?
}

/// What the room needs of PhoneTextures, so the harness can fake it.
struct RoomTextures {
    /// Whether a game on this map would start on converted textures.
    var ready: (_ map: String) async -> Bool
    /// Converts what a game on this map needs, then returns.
    var prepare: (_ map: String) async -> Void
}

/// What the room needs of OfficialFiles, so the harness can fake it.
struct OfficialRoomFiles {
    /// Which of the room's game and map are not on the phone.
    var missing: (_ map: String, _ game: String) -> (game: Bool, map: Bool)
    var download: (_ map: String, _ game: String, @escaping @Sendable (OfficialProgress) -> Void) async throws -> Void
    /// A failed download in plain words.
    var describe: (Error) -> String
}

/// A BAR room's game and map on this phone: there, offered, coming down, or failed.
enum ContentState: Equatable {
    case ready
    case missing(game: Bool, map: Bool)
    case downloading(OfficialProgress)
    case failed(String)
}

/// The room's textures on a phone without BC: converted, being checked, or converting.
/// Ready waits for them; watching does not.
enum TextureState: Equatable { case ready, checking, preparing }

/// The room's map on this phone: there, coming down (0 to 1), or the download failed.
enum MapState: Equatable { case ready, downloading(Double), failed(String) }

/// The room the player is in, kept current from the lobby's events, and every action
/// the room and game setup screens take.
@MainActor @Observable
final class RoomModel {
    let env: RoomEnvironment

    private(set) var battle: Battle
    private(set) var me: User?
    private(set) var gameData: GameData?
    /// The room's chat, oldest first; the strip shows the last two.
    private(set) var chat: [ChatMessage] = []
    /// A line for the error strip; cleared after a few seconds.
    var error: String?
    /// A line that is news, not a failure ("Vote started: set map ..."), in the same strip.
    var notice: String?
    /// The team builder's choice; nil follows the room.
    var chosenTeams: Int?
    var chosenSlots: Int?
    /// The autohost's name, from the rooms list (a Battle carries only its id).
    private(set) var founderName: String?
    /// The room's map on this phone; Ready waits for it.
    private(set) var mapState: MapState = .ready
    /// The room shows its chat in place of the teams (the Room | Chat switch).
    var showingChat = false
    /// Room chat lines not seen while the teams were shown.
    private(set) var unreadChat = 0
    /// How the last vote ended ("Vote passed: start"), shown for a few seconds.
    private(set) var voteResult: (text: String, passed: Bool)?
    private var mapTask: (name: String, task: Task<Void, Never>)?
    /// A BAR room's game and map; Ready waits for them too.
    private(set) var content: ContentState = .ready
    private var contentTask: (id: UUID, key: String, task: Task<Void, Never>)?
    /// The room's map and BAR converted for this phone; Ready waits for them too.
    private(set) var textures: TextureState = .ready
    private var textureTask: (map: String, task: Task<Void, Never>)?
    /// The player tapped Download in this room: a new map or game comes down by itself.
    private var wantsContent = false
    /// Watch was asked for (BAR's rooms list): the running game starts on the phone once
    /// its game and map are here (tryWatch).
    private(set) var watchPending = false
    /// The first content and map checks have run, so `content` and `mapState` are real.
    private var checked = false
    /// tryWatch gave SPADS's welcome (which says the game's age) a moment to arrive.
    private var waitedForAge = false
    private var listening: Task<Void, Never>?

    init(env: RoomEnvironment, battle: Battle) {
        self.env = env
        self.battle = battle
        textures = env.textures == nil ? .ready : .checking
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
            // Status lines that arrived before we listened: joinBattle on the room we are
            // in only returns its current state.
            if let b = try? await env.service.joinBattle(battle.id, password: nil), b.id == battle.id { battle = b }
            checkContent()
            gameData = await env.gameData()
            checkMap()
            checked = true
            checkTextures()
            tryWatch()
            if let h = try? await env.service.history(.battle(battle.id)) { chat = h }
            founderName = (try? await env.service.battles())?.first { $0.id == battle.id }?.founderName
        }
    }

    func stop() {
        listening?.cancel(); listening = nil
        mapTask?.task.cancel(); mapTask = nil
        contentTask?.task.cancel(); contentTask = nil
        textureTask?.task.cancel(); textureTask = nil
    }

    /// Fetches the room's map when the phone lacks it, as Chobby downloads before Ready,
    /// then sends our status again so the room sees us synced.
    func checkMap() {
        // BAR's rooms fetch from BAR's mirrors instead (checkContent).
        guard env.official == nil else { return }
        guard let m = map else { mapState = .ready; return }
        if env.hasMap(m) { mapState = .ready; return }
        if let t = mapTask, t.name == m.name { return }
        mapTask?.task.cancel()
        mapState = .downloading(0)
        let task = Task { [weak self] in
            guard let self else { return }
            // The room may have seen us synced before the lobby data said which archive
            // the map is; send the status again, now unsynced.
            if let s = self.mine?.status { try? await self.env.service.setMyStatus(s, colour: nil) }
            do {
                try await self.env.downloadMap(m) { f in
                    Task { @MainActor [weak self] in
                        if case .downloading = self?.mapState { self?.mapState = .downloading(f) }
                    }
                }
                guard !Task.isCancelled else { return }
                self.mapState = .ready
                self.checkTextures()
                if let s = self.mine?.status { try? await self.env.service.setMyStatus(s, colour: nil) }
            } catch {
                guard !Task.isCancelled else { return }
                self.mapState = .failed((error as? LobbyError)?.description ?? "Map download failed")
            }
            if self.mapTask?.name == m.name { self.mapTask = nil }
        }
        mapTask = (m.name, task)
    }

    func retryMap() { mapTask = nil; checkMap() }

    /// BAR's rooms: whether the room's exact game and map are on the phone. Offers the
    /// download, or starts it when the player already asked for one in this room.
    func checkContent() {
        guard let o = env.official else { return }
        let key = battle.game + "\n" + battle.map
        if let t = contentTask {
            if t.key == key { return }
            t.task.cancel()
            contentTask = nil
        }
        let miss = o.missing(battle.map, battle.game)
        if !miss.game && !miss.map { content = .ready; checkTextures(); tryWatch(); return }
        content = .missing(game: miss.game, map: miss.map)
        if wantsContent { downloadContent() }
    }

    /// Watch the room's running game as soon as the phone has its game and map: the
    /// download starts by itself, then the engine joins as a spectator (rejoinGame).
    func watchWhenReady() {
        watchPending = true
        wantsContent = true
        if case .missing = content { downloadContent() }
        tryWatch()
    }

    private func tryWatch() {
        guard watchPending, checked else { return }
        guard battle.inGame else { watchPending = false; return }
        guard content == .ready, mapState == .ready else { return }
        // SPADS says the game's age just after the join; give it two seconds.
        if gameAge == nil, !waitedForAge {
            waitedForAge = true
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                self?.tryWatch()
            }
            return
        }
        watchPending = false
        // Catching up takes long, or is not known: the room stays open with its warning and
        // the player decides with Watch.
        if catchUpWarning != nil { return }
        Task { await rejoinGame() }
    }

    /// How long the room's game has run; nil when BAR did not say (running at sign in,
    /// before SPADS's welcome).
    var gameAge: TimeInterval? {
        guard battle.inGame, let t = battle.startedAt else { return nil }
        return max(0, Date().timeIntervalSince(t))
    }

    var catchUpKind: CatchUp.Kind {
        CatchUp.kind(maxPlayers: battle.maxPlayers, pve: battle.bots.contains { BattleSummary.pveAIs.contains($0.shortName) })
    }

    /// Watching the running game means catching up from its start: the line to show
    /// before Watch, nil when that takes a minute or less. BAR's rooms only.
    var catchUpWarning: String? {
        guard battle.inGame, env.official != nil, amSpectator else { return nil }
        return CatchUp.warning(gameAge: gameAge, kind: catchUpKind)
    }

    /// Fetches what the room's game and map lack from BAR's mirrors, then sends our status
    /// again so the room sees us synced.
    func downloadContent() {
        guard let o = env.official else { return }
        wantsContent = true
        contentTask?.task.cancel()
        let map = battle.map, game = battle.game, id = UUID()
        content = .downloading(OfficialProgress())
        let task = Task { [weak self] in
            do {
                try await o.download(map, game) { p in
                    Task { @MainActor [weak self] in
                        guard let self, self.contentTask?.id == id, case .downloading = self.content else { return }
                        self.content = .downloading(p)
                    }
                }
                guard !Task.isCancelled, let self else { return }
                self.contentTask = nil
                self.content = .ready
                self.checkTextures()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await self.env.service.refreshSync()
                self.tryWatch()
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self else { return }
                self.contentTask = nil
                self.content = .failed(o.describe(error))
            }
        }
        contentTask = (id, game + "\n" + map, task)
    }

    /// A phone without BC: once the room's game and map are here, converts their textures
    /// before Ready can be set (docs/graphics.md, Textures converted on the phone). The
    /// progress is the lobby's texture panel; the Ready button says why it waits.
    func checkTextures() {
        guard let t = env.textures, checked, content == .ready, mapState == .ready else { return }
        let map = battle.map
        if let old = textureTask {
            if old.map == map { return }
            old.task.cancel()
        }
        textures = .checking
        let task = Task { [weak self] in
            if await t.ready(map) {
                guard !Task.isCancelled, let self else { return }
                self.textures = .ready
                self.textureTask = nil
                return
            }
            guard !Task.isCancelled, let self else { return }
            self.textures = .preparing
            if self.amReady { await self.setReady(false) }
            await t.prepare(map)
            guard !Task.isCancelled else { return }
            self.textures = .ready
            self.textureTask = nil
        }
        textureTask = (map, task)
    }

    /// Which panel the download shows, for its animation (not every progress step).
    var contentStage: Int {
        switch content {
        case .ready: return 0
        case .missing: return 1
        case .downloading: return 2
        case .failed: return 3
        }
    }

    /// Stops the download; what came down stays and the next one resumes it.
    func cancelContent() {
        contentTask?.task.cancel()
        contentTask = nil
        wantsContent = false
        guard let o = env.official else { return }
        let miss = o.missing(battle.map, battle.game)
        content = miss.game || miss.map ? .missing(game: miss.game, map: miss.map) : .ready
    }

    private func apply(_ e: LobbyEvent) {
        switch e {
        case .battle(let b) where b.id == battle.id:
            let newMap = b.map != battle.map, newGame = b.game != battle.game
            battle = b
            // A new map waits for its textures again; the old one's wait ends.
            if newMap || newGame {
                textureTask?.task.cancel(); textureTask = nil
                textures = env.textures == nil ? .ready : .checking
            }
            if newMap || newGame { checkContent() }
            if newMap { checkMap() }
            if newMap || newGame { checkTextures() }
            // The game ended before the phone could watch it.
            if !b.inGame { watchPending = false }
            // The boss turned touch off while we were ready: not ready any more.
            if b.touchBlock != nil, amReady { Task { await setReady(false) } }
        case .leftBattle(let why):
            stop()
            env.onLeave(why)
        case .chat(let m):
            if case .battle(let id) = m.target, id == battle.id {
                chat.append(m)
                if !showingChat && !m.isSystem && m.from.id != me?.id { unreadChat += 1 }
                if m.isSystem, let passed = RoomRules.voteEnd(m.text) {
                    let r = (text: m.text, passed: passed)
                    voteResult = r
                    Task { [weak self] in
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        if self?.voteResult?.text == r.text { self?.voteResult = nil }
                    }
                }
            }
        case .gameStarting(let g): env.onGameStarting(g)
        default: break
        }
    }

    // MARK: What the screens show

    var isBoss: Bool { RoomRules.isBoss(me?.id, battle) }
    var mine: BattleUser? { me.flatMap { battle.user($0.id) } }
    var amSpectator: Bool { mine?.isSpectator ?? true }
    var amReady: Bool { mine?.status.ready ?? false }
    var amPlayer: Bool { mine.map { !$0.isSpectator } ?? false }
    var vote: RoomVote? { battle.vote }
    /// My answer on the open vote: true yes, false no, nil not yet (or not a voter).
    var myVote: Bool? {
        guard let v = vote, let id = me?.id else { return nil }
        if v.yes.contains(id) { return true }
        if v.no.contains(id) { return false }
        return nil
    }
    /// Players ready, of all players (the Start button's second line).
    var readyCount: (ready: Int, of: Int) {
        (battle.players.filter(\.status.ready).count, battle.players.count)
    }

    func chatShown(_ on: Bool) {
        showingChat = on
        if on { unreadChat = 0 }
    }

    func say(_ text: String) async {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        await run { try await self.env.service.say(t, to: .battle(self.battle.id)) }
    }

    var teams: Int { RoomRules.teamCount(battle, chosen: chosenTeams) }
    var layout: (teams: [TeamBlock], spectators: [BattleUser]) {
        RoomRules.layout(battle, teams: chosenTeams, slotsPerTeam: chosenSlots)
    }

    var map: GameMap? { gameData?.maps.maps.first { $0.name == battle.map } }
    var options: OptionsState? { gameData.map { OptionsState(data: $0.modOptions, values: battle.modOptions) } }
    var changedOptions: Int { options?.changed().count ?? 0 }

    var maxUnits: Int {
        guard let o = options, let opt = o.data.option("maxunits") else { return Pace.defaultUnitCap }
        return Int(Double(o.value(opt)) ?? Double(Pace.defaultUnitCap))
    }
    var speed: SpeedRating { SpeedRating.rate(battle, map: map, maxUnits: maxUnits, tier: env.tier) }

    /// "BarHost3, boss ollie, unranked".
    var hostLine: String {
        let host = founderName ?? "Autohost"
        let bosses = battle.bosses.compactMap { id in battle.user(id)?.user.name ?? (id == me?.id ? me?.name : nil) }
        var parts = [host]
        if !bosses.isEmpty { parts.append("boss " + bosses.joined(separator: ", ")) }
        // Only a room that sets ranked_game is ranked: BAR's default is 1, but our rooms
        // are never ranked, and BAR's autohosts send the tag.
        let ranked = OptionsState.truthy(battle.modOptions["ranked_game"] ?? "0")
        parts.append(ranked ? "ranked" : "unranked")
        return parts.joined(separator: ", ")
    }

    /// "3 v 3" from the human ally teams' sizes.
    var teamLine: String {
        layout.teams.filter { $0.pve == nil }.map { "\($0.members.count)" }.joined(separator: " v ")
    }

    /// Others who are not ready (the boss's Start asks once when there are any).
    var notReady: [String] {
        battle.players.filter { !$0.status.ready && $0.id != me?.id }.map(\.user.name)
    }

    func isMe(_ m: RoomMember) -> Bool { m.user?.id == me?.id }
    func canMove(_ m: RoomMember) -> Bool { RoomRules.canMove(m, me: me?.id, in: battle) }

    var barb: AIList.Skirmish? { gameData.flatMap(BotRules.barb) }
    func profileLine(_ bot: BattleBot) -> String? {
        if bot.shortName == "BARb" { return BotProfile.label(bot.options["profile"] ?? barb?.defaultProfile, ai: barb) }
        if let ai = gameData?.ais.lua.first(where: { $0.name == bot.shortName }) {
            if let opt = gameData.flatMap({ BotRules.difficultyOption(ai, $0) }), let o = options {
                return OptionsState.display(opt, o.value(opt))
            }
            return ai.title
        }
        return nil
    }

    func displayName(_ bot: BattleBot) -> String {
        if RoomRules.isPvE(bot) { return gameData?.ais.lua.first { $0.name == bot.shortName }?.title ?? bot.name }
        return bot.name
    }

    func pveTitle(_ shortName: String) -> String {
        gameData?.ais.lua.first { $0.name == shortName }?.title ?? shortName
    }

    // MARK: Actions

    func leave() async {
        await run { try await self.env.service.leaveBattle() }
    }

    func toggleReady() async {
        guard let s = mine?.status, s.isPlayer else { return }
        if !s.ready, let why = touchBlock {
            // Not playable by touch: Ready stays off, with the reason, download or not.
            await run { throw LobbyError.refused(why.reason) }
            return
        }
        guard (mapState == .ready && content == .ready && textures == .ready) || s.ready else { return }
        UIImpactFeedbackGenerator(style: s.ready ? .light : .heavy).impactOccurred()
        await setReady(!s.ready)
    }

    private func setReady(_ on: Bool) async {
        guard var s = mine?.status, s.isPlayer, s.ready != on else { return }
        s.ready = on
        await run { try await self.env.service.setMyStatus(s, colour: nil) }
    }

    /// Set when the room's options stop the phone's touch controls (BarLobby TouchCheck):
    /// Ready is blocked; watching is not, as BAR gives spectators user widgets always.
    var touchBlock: TouchBlock? { battle.touchBlock }

    /// Spectate, or take a seat on the emptiest team.
    func toggleSpectate() async {
        guard let m = mine else { return }
        if m.isSpectator {
            let target = layout.teams.filter { $0.pve == nil }.max { $0.freeSlots < $1.freeSlots }?.allyTeam ?? 0
            await move(.user(m), to: target)
        } else {
            await move(.user(m), to: nil)
        }
    }

    func move(_ m: RoomMember, to allyTeam: Int?) async {
        guard canMove(m) else { return }
        if m.status.isPlayer, m.status.allyTeam == allyTeam { return }
        if !m.status.isPlayer, allyTeam == nil { return }
        await run { try await RoomRules.applyMove(m, to: allyTeam, in: self.battle, me: self.me?.id, lobby: self.env.service) }
    }

    /// Start readies the boss first (the room counts the boss too); `force` starts with
    /// others not ready (!forcestart), after the confirm sheet.
    func start(force: Bool = false) async {
        await run {
            if var s = self.mine?.status, s.isPlayer, !s.ready {
                if self.textures != .ready { throw LobbyError.refused("Preparing textures: Ready once they are done") }
                s.ready = true
                try await self.env.service.setMyStatus(s, colour: nil)
            }
            if force { try await self.env.service.forceStart() } else { try await self.env.service.start() }
        }
    }

    /// A player who is not boss: ready first (the room counts the caller too), then
    /// `!cv start`, or `!cv forcestart` after the confirm sheet when others are not ready.
    func callStartVote(force: Bool = false) async {
        await run {
            if var s = self.mine?.status, s.isPlayer, !s.ready {
                if self.textures != .ready { throw LobbyError.refused("Preparing textures: Ready once they are done") }
                s.ready = true
                try await self.env.service.setMyStatus(s, colour: nil)
            }
            try await self.env.service.callStartVote(force: force)
        }
    }

    func rejoinGame() async { await run { try await self.env.service.rejoinGame() } }

    func vote(_ yes: Bool) async {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        await run { try await self.env.service.vote(yes) }
    }

    func makeBoss(_ u: BattleUser) async { await run { try await self.env.service.setBoss(u.id) } }

    var hasParties: Bool { env.service.hasParties }
    func inviteToParty(_ u: BattleUser) async { await run { try await self.env.service.inviteToParty(u.id) } }

    func setMySide(_ side: Int) async {
        guard var s = mine?.status else { return }
        s.side = side
        await run {
            if self.isBoss, let d = self.gameData {
                let need = BotRules.neededOptions(side: side, d, in: self.battle)
                if !need.isEmpty { try await self.env.service.setModOptions(need) }
            }
            try await self.env.service.setMyStatus(s, colour: nil)
        }
    }

    func setMyColour(_ c: TeamColour) async {
        guard let s = mine?.status else { return }
        await run { try await self.env.service.setMyStatus(s, colour: c) }
    }

    func setHandicap(_ u: BattleUser, _ h: Int) async {
        var s = u.status
        s.handicap = max(0, min(100, h))
        await run {
            if u.id == self.me?.id { try await self.env.service.setMyStatus(s, colour: nil) }
            else { try await self.env.service.force(u.user.name, status: s) }
        }
    }

    func kick(_ u: BattleUser) async { await run { try await self.env.service.kick(u.user.name) } }

    func addBARb(allyTeam: Int, profile: String, side: Int) async {
        guard let barb, let d = gameData else { return }
        await run {
            let need = BotRules.neededOptions(side: side, d, in: self.battle)
            if !need.isEmpty { try await self.env.service.setModOptions(need) }
            _ = try await self.env.service.addBot(shortName: barb.shortName, version: barb.version,
                                                  options: ["profile": profile],
                                                  status: BotRules.status(allyTeam: allyTeam, side: side, in: self.battle))
        }
    }

    func addLuaAI(_ ai: AIList.LuaAI, allyTeam: Int) async {
        await run {
            _ = try await self.env.service.addBot(shortName: ai.name, version: nil, options: [:],
                                                  status: BotRules.status(allyTeam: allyTeam, side: 0, in: self.battle))
        }
    }

    func addPvE(_ ai: AIList.LuaAI, difficulty: String?) async {
        guard let d = gameData else { return }
        await run { try await BotRules.addPvE(ai, difficulty: difficulty, teams: self.teams, in: self.battle, d,
                                              lobby: self.env.service) }
    }

    func removeBot(_ bot: BattleBot) async { await run { try await self.env.service.removeBot(name: bot.name) } }

    func updateBot(_ bot: BattleBot) async {
        await run {
            if let d = self.gameData {
                let need = BotRules.neededOptions(side: bot.status.side, d, in: self.battle)
                if !need.isEmpty, self.isBoss { try await self.env.service.setModOptions(need) }
            }
            try await self.env.service.updateBot(bot)
        }
    }

    func setMap(_ m: GameMap) async {
        await run {
            try await self.env.service.setMap(m.name)
            try await StartBoxes.apply(StartBoxes.forTeams(self.teams, map: m), over: self.battle.startBoxes,
                                       lobby: self.env.service)
        }
    }

    /// A map by name, without its start boxes (test hook `map=<name>`).
    func setMap(named name: String) async { await run { try await self.env.service.setMap(name) } }

    /// Sends only what differs from what the room has.
    func setOptions(_ values: [String: String]) async {
        let diff = values.filter { k, v in battle.modOptions[k] != v }
        guard !diff.isEmpty else { return }
        await run { try await self.env.service.setModOptions(diff) }
    }

    /// The team builder: ally teams, seats, start boxes from the map's set.
    func setTeams(_ n: Int, slots: Int) async {
        chosenTeams = n
        chosenSlots = slots
        let boxes = StartBoxes.forTeams(n, map: map)
        let pve = Set(battle.bots.filter(RoomRules.isPvE).map(\.status.allyTeam))
        await run {
            try await StartBoxes.apply(boxes, over: self.battle.startBoxes.filter { !pve.contains($0.key) },
                                       lobby: self.env.service)
            // Anyone left on a team that no longer exists goes to the last one.
            for block in self.layout.teams where block.pve == nil && block.allyTeam >= n {
                for m in block.members { try await RoomRules.applyMove(m, to: n - 1, in: self.battle, me: self.me?.id,
                                                                     lobby: self.env.service) }
            }
        }
    }

    func balance() async {
        await run { try await BotRules.balance(self.battle, teams: self.teams, me: self.me?.id, lobby: self.env.service) }
    }

    func fill(profile: String) async {
        guard let d = gameData else { return }
        let slots = chosenSlots ?? layout.teams.first?.slots ?? 1
        await run { try await BotRules.fill(self.battle, teams: self.teams, slots: slots, profile: profile, d,
                                            lobby: self.env.service) }
    }

    func addFriend(_ u: User) async { await run { try await self.env.service.addFriend(name: u.name) } }

    private func run(_ body: @escaping @MainActor () async throws -> Void) async {
        do { try await body() } catch LobbyError.voteStarted(let what) {
            // BAR's SPADS put the ask to the room's vote: news, not a failure.
            let line = LobbyError.voteStarted(what).description
            notice = line
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if self?.notice == line { self?.notice = nil }
            }
        } catch {
            self.error = (error as? LobbyError)?.description ?? "\(error)"
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            let shown = self.error
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if self?.error == shown { self?.error = nil }
            }
        }
    }
}
