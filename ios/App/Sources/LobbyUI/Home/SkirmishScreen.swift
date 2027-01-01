import BarContent
import BarLobby
import SwiftUI

/// Offline play (docs/content.md): whether the phone has the whole game to play without
/// the network, and the cache the skirmish screen draws its maps from.
enum OfflinePlay {
    /// No content server: the game and starter maps come from BAR's mirrors instead,
    /// fetched on the first Start (OfficialFiles, Offline skirmish).
    static var fromMirrors: Bool { Settings.contentURL == nil }
    /// Offline play is possible or can be made so: content synced, or BAR's mirrors.
    static var available: Bool { contentReady || fromMirrors }
    /// The game an offline skirmish plays: the content server's, or BAR's fetched one.
    static var game: String? {
        if let g = Skirmish.cachedGame() { return g }
        return fromMirrors && OfficialFiles.shared.hasOfflineGame ? OfficialFiles.offlineGame : nil
    }

    /// The last full content sync finished for the manifest on the phone.
    static var contentReady: Bool {
        let state = SyncState.load(from: AppPaths.contentDir.appendingPathComponent(".bar-sync/state.json"))
        struct M: Decodable { var id: String }
        guard let done = state.completedID,
              let data = try? Data(contentsOf: AppPaths.cachedManifest),
              let m = try? JSONDecoder().decode(M.self, from: data) else { return false }
        return done == m.id
    }

    /// Online, after the content sync: keep the lobby data and the minimaps of the maps on
    /// the phone, so the skirmish screen has them with no network.
    static func warmCache() async {
        guard let d = await Lobby.loadGameData() else { return }
        for m in d.maps.maps where MapFiles.shared.has(m) {
            _ = await MapImages.shared.load(d.url(m.images.thumb))
        }
    }
}

/// The skirmish screen's choices, remembered between launches.
@MainActor @Observable
final class SkirmishModel {
    enum Side: String, CaseIterable, Identifiable {
        case armada = "Armada", cortex = "Cortex", legion = "Legion", random = "Random"
        var id: String { rawValue }
        var icon: String { rawValue.lowercased() }
    }

    private(set) var gameData: GameData?
    /// Maps whose archive is on the phone, by name.
    private(set) var maps: [GameMap] = []
    private(set) var loaded = false
    var map: String { didSet { UserDefaults.standard.set(map, forKey: "BarOfflineMap") } }
    var difficulty: QuickDifficulty { didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: "BarOfflineDifficulty") } }
    var side: Side { didSet { UserDefaults.standard.set(side.rawValue, forKey: "BarOfflineSide") } }
    /// Fetching the game or the map from BAR's mirrors before a start, 0 to 1.
    private(set) var downloading: Double?
    private(set) var downloadError: String?
    /// Converting the game's and map's textures before the start, on a phone without BC
    /// (PhoneTextures): a game never starts on DXT textures it could have had as ASTC.
    private(set) var preparing = false
    /// The map whose textures were checked last; Start runs once they are.
    @ObservationIgnored private var preparedMap: String?
    /// Set by the app to start the engine.
    @ObservationIgnored var play: ((Skirmish) -> Void)?

    init() {
        let d = UserDefaults.standard
        map = d.string(forKey: "BarOfflineMap") ?? "Red Comet Remake 1.8"
        difficulty = QuickDifficulty(rawValue: d.object(forKey: "BarOfflineDifficulty") as? Int ?? 2) ?? .medium
        side = Side(rawValue: d.string(forKey: "BarOfflineSide") ?? "") ?? .armada
    }

    func load() async {
        gameData = await Lobby.loadGameData()
        maps = (gameData?.maps.maps ?? []).filter { MapFiles.shared.has($0) }
        if OfflinePlay.fromMirrors {
            // BAR's starter maps, on the phone or fetched on Start.
            maps += OfficialFiles.starterMaps.filter { m in !maps.contains { $0.name == m.name } }
        }
        maps.sort { $0.name < $1.name }
        if !maps.isEmpty, !maps.contains(where: { $0.name == map }) {
            map = maps.first { $0.name == "Red Comet Remake 1.8" }?.name ?? maps[0].name
        }
        loaded = true
        // Test hook: `-BarTestSkirmishStart YES` presses Start once, after the first load.
        if UserDefaults.standard.bool(forKey: "BarTestSkirmishStart"), !testStarted {
            testStarted = true
            start()
        }
    }
    @ObservationIgnored private var testStarted = false

    var selected: GameMap? { maps.first { $0.name == map } }

    /// Start fetches the game or the map from BAR's mirrors first.
    var needsDownload: Bool {
        guard OfflinePlay.fromMirrors else { return false }
        return OfflinePlay.game == nil || !(MapFiles.shared.hasKnown(mapNamed: map) || OfficialFiles.shared.content.has(map: map))
    }

    /// Why Start cannot run, or nil.
    var blocker: String? {
        if !loaded { return "Loading" }
        if let d = downloading { return "Downloading from BAR's mirrors, \(Int(d * 100))%" }
        if preparing {
            let p = PhoneTextures.shared.progress
            return "Preparing textures" + (p.map { ", \(Int($0.fraction * 100))%" } ?? "")
        }
        if let e = downloadError { return e }
        if OfflinePlay.game == nil && !OfflinePlay.fromMirrors { return "No game on the phone yet: start once online" }
        if maps.isEmpty { return gameData == nil ? "No map list yet: start once online" : "No maps on the phone" }
        return nil
    }

    func start() {
        guard downloading == nil, !preparing, loaded else { return }
        downloadError = nil
        if needsDownload {
            // The game and map from BAR's mirrors, then the start.
            downloading = 0
            let m = map
            Task {
                do {
                    _ = try await OfficialFiles.shared.ensureOffline(map: m) { p in
                        Task { @MainActor [weak self] in self?.downloading = p.fraction }
                    }
                    downloading = nil
                    start()
                } catch {
                    downloading = nil
                    downloadError = OfficialFiles.plainWords(error)
                }
            }
            return
        }
        guard blocker == nil, let game = OfflinePlay.game else { return }
        if PhoneTextures.shared.needed && preparedMap != map {
            // The textures first, then the start (docs/graphics.md, Textures converted on
            // the phone). Quick when they are done already.
            preparing = true
            let m = map
            Task {
                await PhoneTextures.shared.prepare(map: m)
                preparing = false
                preparedMap = m
                start()
            }
            return
        }
        preparedMap = nil
        var s = Skirmish(game: game)
        s.map = map
        s.boxes = StartBoxes.forTeams(2, map: selected)
        let pick: Side = side == .random ? [.armada, .cortex].randomElement()! : side
        s.side = pick.rawValue
        // BARb plays Armada and Cortex only (it logs "Ignoring Legion").
        s.aiSide = pick == .armada ? "Cortex" : "Armada"
        s.aiProfile = difficulty.barbProfile
        s.playerBonus = difficulty.playerBonus
        if let f = gameData?.factions.factions.first(where: { $0.side == pick.rawValue }) {
            s.extraModOptions = f.needsModoptions
        } else if pick == .legion {
            s.extraModOptions = ["experimentallegionfaction": "1"]
        }
        let name = Settings.playerName.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty { s.playerName = name }
        AppLog.write("skirmish screen: start \(s.map), \(difficulty.title), \(s.side)")
        play?(s)
    }
}

/// Skirmish against BARb on this phone: map, difficulty, faction, Start. The offline
/// home when there is no network, a page over the tabs when online.
struct SkirmishScreen: View {
    @Bindable var model: SkirmishModel
    var offline: Bool
    var onBack: () -> Void
    var onOnline: () -> Void

    var body: some View {
        BarScreen(background: .lobby) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    BarHeading("Map", extra: model.maps.isEmpty ? nil : OfflinePlay.fromMirrors ? "\(model.maps.count)" : "\(model.maps.count) on the phone").padding(.top, 12)
                    mapStrip.padding(.top, 8)
                    BarHeading("Opponent", extra: "BARb").padding(.top, 14)
                    DifficultyPicker(selection: $model.difficulty).padding(.top, 8)
                    BarHeading("Faction").padding(.top, 14)
                    factions.padding(.top, 8)
                    TexturePanel().padding(.top, 8)
                }
                .padding(.bottom, 12)
            }
            startBar
        }
        .task { if !model.loaded { await model.load() } }
    }

    private var header: some View {
        Group {
            if offline {
                BarHeader("BEYOND ALL REASON", sub: "Offline: skirmish on this phone") {
                    BarArt.image("logo/logo.png").aspectRatio(contentMode: .fit).frame(width: 36, height: 36)
                } trailing: {
                    BarHeaderButton("Go online", action: onOnline)
                }
            } else {
                BarHeader("Skirmish", sub: "On this phone, no server", leading: {
                    BarHeaderButton("Back", action: onBack)
                })
            }
        }
    }

    private var mapStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.maps) { m in mapCard(m).id(m.name) }
                    if model.maps.isEmpty {
                        Text(model.blocker ?? "").barText(12, .regular, Bar.grey).frame(height: 120)
                    }
                }
                .padding(.horizontal, Bar.margin)
            }
            .padding(.horizontal, -Bar.margin)
            // The chosen map in view when the list arrives.
            .onChange(of: model.loaded) { proxy.scrollTo(model.map, anchor: .center) }
            .onAppear { if model.loaded { proxy.scrollTo(model.map, anchor: .center) } }
        }
    }

    private func mapCard(_ m: GameMap) -> some View {
        let on = model.map == m.name
        return Button { model.map = m.name } label: {
            VStack(alignment: .leading, spacing: 1) {
                Minimap(map: m, url: model.gameData?.url(m.images.thumb), numbers: false)
                    .frame(width: 128, height: 96)
                Text(m.titleParts.0).barText(12, .medium).lineLimit(1).minimumScaleFactor(0.8).padding(.top, 5)
                Text(m.mobile ? "Phone map" : m.titleParts.1).barText(10, .regular, m.mobile ? Bar.link : Bar.grey)
                    .lineLimit(1)
                Text(m.sizeLine).barText(10, .regular, Bar.dim).lineLimit(1)
            }
            .frame(width: 128, alignment: .leading)
            .padding(7)
        }
        .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.9))
    }

    private var factions: some View {
        HStack(spacing: 6) {
            ForEach(SkirmishModel.Side.allCases) { f in
                let on = model.side == f
                Button { model.side = f } label: {
                    VStack(spacing: 3) {
                        BarIcon(.factionNamed(f.icon), size: 34)
                        Text(f.rawValue).barText(11, .medium, on ? Bar.white : Bar.grey)
                    }
                    .frame(maxWidth: .infinity).frame(height: 62)
                }
                .buttonStyle(.bar(on ? .default : .simple, focused: on, k: 0.9))
            }
        }
    }

    private var startBar: some View {
        VStack(spacing: 4) {
            if let b = model.blocker, model.loaded {
                Text(b).barText(11, .regular, Bar.orange)
            }
            BarButton("\(model.needsDownload ? "Download and start" : "Start") \(model.selected?.titleParts.0 ?? "skirmish")",
                      kind: .link, size: 15, face: .heading, height: Bar.primaryTouch) { model.start() }
                .disabled(model.downloading != nil || model.preparing || (model.blocker != nil && model.downloadError == nil))
        }
        .padding(.vertical, 6)
    }
}
