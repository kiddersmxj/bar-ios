import BarLobby
import SwiftUI

/// Add to a team (mockup 5): BARb with its four profiles and a faction, then Raptors and
/// Scavengers (each on an ally team of its own, one per room, with the base difficulty
/// from raptor_difficulty or scav_difficulty), then the Simple AIs folded away.
struct BotSheet: View {
    var model: RoomModel
    var allyTeam: Int
    var onClose: () -> Void

    @AppStorage("BarBotProfile") private var profile = "hard"
    @AppStorage("BarBotSide") private var side = 1
    @State private var pveDifficulty: [String: String] = [:]
    @State private var showOthers = false

    var body: some View {
        BarSheet("Add to Team \(allyTeam + 1)", onCancel: onClose) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    if let barb = model.barb { barbCard(barb) }
                    if let d = model.gameData {
                        ForEach(BotRules.pve(d), id: \.name) { ai in pveCard(ai, d) }
                        others(d)
                    } else {
                        Text("Loading the game's AI list").barText(12, .regular, Bar.grey)
                    }
                }
            }
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func barbCard(_ barb: AIList.Skirmish) -> some View {
        let profiles = BotProfile.list(barb)
        let factions = model.gameData?.factions.factions ?? []
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                BarIcon(.robot, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("BARb").barText(16, .heading)
                    Text("BARbarian AI, does not cheat").barText(11, .regular, Bar.grey)
                }
            }
            Text("Difficulty").barText(11.5, .regular, Bar.grey)
            HStack(spacing: 5) {
                ForEach(profiles) { p in
                    let on = p.key == profile
                    Button { profile = p.key } label: {
                        VStack(spacing: 0) {
                            BarIcon(.rank(p.rank + 1), size: 18)
                            Text(p.difficulty).barText(11.5, .medium, on ? Bar.white : Bar.grey)
                            Text(p.style).barText(9.5, .regular, on ? Bar.white : Bar.grey)
                        }
                        .frame(maxWidth: .infinity).frame(height: 54)
                    }
                    .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
                }
            }
            Text("Faction").barText(11.5, .regular, Bar.grey)
            HStack(spacing: 5) {
                ForEach(factions.indices, id: \.self) { i in
                    let on = i == side
                    Button { side = i } label: {
                        BarIcon(.faction(i), size: 24).frame(width: 46, height: 38)
                    }
                    .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
                    .accessibilityLabel(factions[i].side)
                }
                Spacer(minLength: 4)
                BarButton("Add", kind: .positive, size: 14, face: .heading, height: 38) {
                    let p = profile, s = side < factions.count ? side : 0
                    onClose()
                    Task { await model.addBARb(allyTeam: allyTeam, profile: p, side: s) }
                }
                .frame(width: 84)
            }
            if side < factions.count, !factions[side].needsModoptions.isEmpty {
                Text("\(factions[side].side) turns on its experimental option for this game.")
                    .barText(10, .regular, Bar.orange)
            }
        }
        .padding(12)
        .barButtonBackground(.link, focused: true, k: 0.9)
    }

    private func pveCard(_ ai: AIList.LuaAI, _ d: GameData) -> some View {
        let present = BotRules.present(ai.name, in: model.battle)
        let opt = BotRules.difficultyOption(ai, d)
        let items = (opt?.items ?? []).map { ($0.key, $0.name ?? $0.key) }
        let chosen = Binding<String>(
            get: { pveDifficulty[ai.name] ?? model.options.flatMap { o in opt.map { o.value($0) } } ?? "normal" },
            set: { pveDifficulty[ai.name] = $0 })
        let raptors = ai.name == "RaptorsAI"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                BarIcon(raptors ? .raptors : .scavengers, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ai.title).barText(16, .heading)
                    Text(raptors ? "Alien hordes on their own team, one per game"
                                 : "Scavenger waves on their own team, one per game")
                        .barText(10.5, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Text("Difficulty").barText(11.5, .regular, Bar.grey)
                if !items.isEmpty {
                    BarCombo(selection: chosen, options: items, enabled: model.isBoss || present == nil)
                }
                if let present {
                    BarButton("Remove", kind: .negative, size: 13, height: 34) {
                        Task { await model.removeBot(present) }
                    }
                    .frame(width: 84)
                } else {
                    BarButton("Add", kind: .link, size: 13, height: 34) {
                        let diff = chosen.wrappedValue
                        onClose()
                        Task { await model.addPvE(ai, difficulty: diff) }
                    }
                    .frame(width: 84)
                }
            }
            Text("Waves and the \(raptors ? "queen" : "boss") are in Options, \(ai.title).").barText(10.5, .regular, Bar.dim)
        }
        .padding(12)
        .barButtonBackground(.simple, k: 0.9)
    }

    @ViewBuilder private func others(_ d: GameData) -> some View {
        let list = BotRules.others(d)
        if !list.isEmpty {
            VStack(spacing: 6) {
                Button { withAnimation(.easeOut(duration: 0.15)) { showOthers.toggle() } } label: {
                    Text("Other AIs: " + list.map(\.title).joined(separator: ", "))
                        .barText(11.5, .medium, Bar.grey).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity).frame(height: 40)
                }
                .buttonStyle(.bar(.simple, k: 0.9))
                if showOthers {
                    ForEach(list, id: \.name) { ai in
                        HStack {
                            BarIcon(.robot, size: 20)
                            Text(ai.title).barText(12.5, .medium)
                            Spacer()
                            BarButton("Add", kind: .positive, size: 12, height: Bar.touch) {
                                onClose()
                                Task { await model.addLuaAI(ai, allyTeam: allyTeam) }
                            }
                            .frame(width: 70)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .barButtonBackground(.simple, k: 0.9)
                    }
                }
            }
        }
    }
}
