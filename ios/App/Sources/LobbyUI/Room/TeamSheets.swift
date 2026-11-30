import BarLobby
import SwiftUI

/// The boss's Teams (Options, Teams): how many ally teams and seats per team, Balance,
/// Fill with BARb. The start boxes follow the map's set for that team count.
struct TeamBuilderSheet: View {
    var model: RoomModel
    var onClose: () -> Void

    @State private var teams = 2
    @State private var slots = 2
    @AppStorage("BarBotProfile") private var profile = "hard"

    var body: some View {
        BarSheet("Teams", onCancel: onClose) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Ally teams").barText(11.5, .regular, Bar.grey)
                chips([2, 3, 4], selected: teams) { teams = $0; slots = min(slots, maxSlots) }
                Text("Seats per team").barText(11.5, .regular, Bar.grey)
                chips(Array(1...max(1, maxSlots)), selected: slots) { slots = $0 }
                Text("\(teams) x \(slots) on \(model.map?.titleParts.0 ?? model.battle.map), up to \(model.battle.maxPlayers) in the room")
                    .barText(10.5, .regular, Bar.dim)
                BarButton("Apply", kind: .link, size: 14, face: .heading, height: Bar.primaryTouch) {
                    let t = teams, s = slots
                    onClose()
                    Task { await model.setTeams(t, slots: s) }
                }
                BarLine().padding(.vertical, 2)
                BarButton("Balance players", size: 13, height: 38) {
                    onClose()
                    Task { await model.balance() }
                }
                if let barb = model.barb {
                    Text("Fill free seats with BARb").barText(11.5, .regular, Bar.grey)
                    HStack(spacing: 5) {
                        ForEach(BotProfile.list(barb)) { p in
                            let on = p.key == profile
                            Button { profile = p.key } label: {
                                VStack(spacing: 0) {
                                    Text(p.difficulty).barText(11, .medium, on ? Bar.white : Bar.grey)
                                    Text(p.style).barText(9, .regular, on ? Bar.white : Bar.grey)
                                }
                                .frame(maxWidth: .infinity).frame(height: 40)
                            }
                            .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
                        }
                    }
                    BarButton("Fill", kind: .positive, size: 14, face: .heading, height: 38) {
                        let p = profile
                        onClose()
                        Task { await model.fill(profile: p) }
                    }
                }
            }
        }
        .onAppear {
            teams = min(4, max(2, model.teams))
            slots = min(maxSlots, model.layout.teams.first?.slots ?? 2)
        }
    }

    private var maxSlots: Int { max(1, min(8, model.battle.maxPlayers / teams)) }

    private func chips(_ values: [Int], selected: Int, pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 5) {
            ForEach(values, id: \.self) { n in
                let on = n == selected
                Button { pick(n) } label: {
                    Text("\(n)").barText(13, .medium, on ? Bar.white : Bar.grey).frame(width: 40, height: Bar.touch)
                }
                .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
            }
            Spacer(minLength: 0)
        }
    }
}

/// A row's actions (hold and let go, or tap), Chobby's per-user menu: own faction and
/// colour; the boss moves, spectates, gives a bonus or kicks others; bots get profile,
/// faction and Remove; anyone can message or befriend a player.
struct MemberSheet: View {
    var model: RoomModel
    var member: RoomMember
    var onClose: () -> Void

    var body: some View {
        BarSheet(title, onCancel: onClose) {
            VStack(alignment: .leading, spacing: 10) {
                switch member {
                case .user(let u): userActions(u)
                case .bot(let b): botActions(b)
                }
            }
        }
    }

    private var title: String {
        switch member {
        case .user(let u): return model.isMe(member) ? "\(u.user.name) (you)" : u.user.name
        case .bot(let b): return model.displayName(b)
        }
    }

    @ViewBuilder private func userActions(_ u: BattleUser) -> some View {
        let mine = model.isMe(member)
        let boss = model.isBoss
        if mine && u.status.isPlayer {
            label("Faction")
            factions(u.status.side) { s in Task { await model.setMySide(s) } }
            label("Colour")
            HStack(spacing: 5) {
                ForEach(LocalLobby.colours.indices, id: \.self) { i in
                    let c = LocalLobby.colours[i]
                    let on = c == u.colour
                    Button { Task { await model.setMyColour(c) } } label: {
                        Rectangle().fill(Color(.sRGB, red: c.r, green: c.g, blue: c.b))
                            .frame(width: 18, height: 18).frame(width: 34, height: Bar.touch)
                    }
                    .buttonStyle(.bar(on ? .default : .simple, focused: on, k: 0.7))
                }
            }
        }
        if boss && u.status.isPlayer {
            label("Bonus \(u.status.handicap)%")
            HStack(spacing: 5) {
                ForEach([0, 10, 25, 50], id: \.self) { h in
                    let on = h == u.status.handicap
                    Button { Task { await model.setHandicap(u, h) } } label: {
                        Text("\(h)%").barText(12, .medium, on ? Bar.white : Bar.grey).frame(width: 52, height: Bar.touch)
                    }
                    .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
                }
            }
        }
        if model.canMove(member) {
            label("Move to")
            moveButtons(allowSpectate: u.status.isPlayer)
        }
        if !mine {
            HStack(spacing: 6) {
                BarButton("Message", size: 12.5, height: 38) {
                    onClose()
                    model.env.openChat(.direct(u.id))
                }
                BarButton("Add friend", size: 12.5, height: 38) {
                    onClose()
                    Task { await model.addFriend(u.user) }
                }
            }
            if model.hasParties {
                BarButton("Invite to party", size: 12.5, height: 38) {
                    onClose()
                    Task { await model.inviteToParty(u) }
                }
            }
            if boss {
                HStack(spacing: 6) {
                    BarButton("Make boss", size: 12.5, height: 38) {
                        onClose()
                        Task { await model.makeBoss(u) }
                    }
                    BarButton("Kick from room", kind: .negative, size: 12.5, height: 38) {
                        onClose()
                        Task { await model.kick(u) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func botActions(_ b: BattleBot) -> some View {
        let canEdit = model.isBoss || b.owner == model.me?.id
        if b.shortName == "BARb", let barb = model.barb, canEdit {
            label("Difficulty")
            HStack(spacing: 5) {
                ForEach(BotProfile.list(barb)) { p in
                    let on = p.key == (b.options["profile"] ?? barb.defaultProfile)
                    Button {
                        var nb = b; nb.options["profile"] = p.key
                        Task { await model.updateBot(nb) }
                    } label: {
                        VStack(spacing: 0) {
                            BarIcon(.rank(p.rank + 1), size: 16)
                            Text(p.difficulty).barText(10.5, .medium, on ? Bar.white : Bar.grey)
                            Text(p.style).barText(9, .regular, on ? Bar.white : Bar.grey)
                        }
                        .frame(maxWidth: .infinity).frame(height: 52)
                    }
                    .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
                }
            }
        }
        if !RoomRules.isPvE(b) && canEdit {
            label("Faction")
            factions(b.status.side) { s in
                var nb = b; nb.status.side = s
                Task { await model.updateBot(nb) }
            }
            label("Move to")
            moveButtons(allowSpectate: false)
        }
        if RoomRules.isPvE(b) {
            Text("Its difficulty, waves and boss are in Game options, \(model.displayName(b)).")
                .barText(11, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true)
        }
        if canEdit {
            BarButton("Remove", kind: .negative, size: 13, height: 38) {
                onClose()
                Task { await model.removeBot(b) }
            }
        }
    }

    private func label(_ s: String) -> some View { Text(s).barText(11.5, .regular, Bar.grey) }

    private func factions(_ current: Int, pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 5) {
            ForEach((model.gameData?.factions.factions ?? []).indices, id: \.self) { i in
                let on = i == current
                Button { pick(i) } label: { BarIcon(.faction(i), size: 24).frame(width: 50, height: 38) }
                    .buttonStyle(.bar(on ? .link : .simple, focused: on, k: 0.8))
            }
        }
    }

    private func moveButtons(allowSpectate: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(model.layout.teams.filter { $0.pve == nil }) { block in
                let here = member.status.isPlayer && member.status.allyTeam == block.allyTeam
                Button {
                    onClose()
                    Task { await model.move(member, to: block.allyTeam) }
                } label: {
                    HStack(spacing: 5) {
                        TeamSquare(allyTeam: block.allyTeam)
                        Text("\(block.allyTeam + 1)").barText(12.5, .medium)
                    }
                    .frame(width: 50, height: Bar.touch)
                }
                .buttonStyle(.bar(here ? .default : .simple, focused: here, k: 0.8))
                .disabled(here || block.freeSlots == 0)
            }
            if allowSpectate {
                Button {
                    onClose()
                    Task { await model.move(member, to: nil) }
                } label: {
                    Text("Spectate").barText(12, .medium).padding(.horizontal, 10).frame(height: Bar.touch)
                }
                .buttonStyle(.bar(.simple, k: 0.8))
            }
        }
    }
}
