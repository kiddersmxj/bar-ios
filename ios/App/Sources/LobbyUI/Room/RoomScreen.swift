import BarLobby
import SwiftUI
import UIKit

/// The room (mockup 3, docs/lobby-design.md Room): header, map panel with start boxes,
/// one block per ally team, spectators, the chat strip, Spectate and Ready or Start.
/// Hold a row 0.3 s to lift it and drag it to another team or to Spectators; hold and
/// let go in place, or tap, for the row's actions. Game setup (map picker, bots, teams,
/// options) opens from here.
struct RoomScreen: View {
    @State var model: RoomModel

    enum Page: Hashable { case room, maps, options }
    enum Sheet: Identifiable, Hashable {
        case bots(Int), teams, member(String), confirmStart
        var id: String {
            switch self {
            case .bots(let t): return "bots\(t)"
            case .teams: return "teams"
            case .member(let m): return "m" + m
            case .confirmStart: return "start"
            }
        }
    }
    enum DropTarget: Hashable { case team(Int), spectators }

    struct Drag {
        var member: RoomMember
        var location: CGPoint
        var width: CGFloat
        var moved = false
        var over: DropTarget?
    }

    @State private var page: Page = .room
    @State private var sheet: Sheet?
    @State private var drag: Drag?
    @State private var targets: [DropTarget: CGRect] = [:]
    @State private var rowWidth: CGFloat = 300

    /// `page` and `sheet` open a setup screen at once (the harness's screenshots).
    /// `lift` holds that row up over the first team, as a drag would (harness only).
    init(model: RoomModel, page: Page = .room, sheet: Sheet? = nil, lift: String? = nil) {
        _model = State(initialValue: model)
        _page = State(initialValue: page)
        _sheet = State(initialValue: sheet)
        self.lift = lift
    }
    private var lift: String?

    var body: some View {
        ZStack {
            switch page {
            case .room: room
            case .maps: MapPicker(model: model) { page = .room }
            case .options: OptionsScreen(model: model) { page = .room }
            }
            if let sheet { sheetView(sheet) }
        }
        .task { model.start() }
        .task(id: lift) {
            guard let lift else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let m = model.layout.spectators.map({ RoomMember.user($0) }).first(where: { $0.id == lift })
                    ?? model.layout.teams.flatMap(\.members).first(where: { $0.id == lift }),
                  let r = targets[.team(0)] else { return }
            drag = Drag(member: m, location: CGPoint(x: r.midX - 40, y: r.maxY - 20), width: rowWidth, moved: true, over: .team(0))
        }
    }

    // MARK: Room

    private var room: some View {
        BarScreen(background: .room) {
            BarHeader(model.battle.title, sub: model.hostLine) {
                BarHeaderButton("Leave") { Task { await model.leave() } }
            } trailing: {
                optionsButton
            }
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    mapPanel
                    ForEach(model.layout.teams) { block in teamBlock(block) }
                    spectators
                }
                .padding(.top, 10)
                .padding(.bottom, 8)
            }
            .scrollDisabled(drag != nil)
            chatStrip
            bottomBar
        }
        .coordinateSpace(name: "room")
        .onPreferenceChange(DropFramesKey.self) { targets = $0 }
        .overlay {
            if let drag {
                row(drag.member, lifted: true)
                    .frame(width: drag.width)
                    // Follows the finger up and down, kept inside the margins.
                    .position(x: (targets.values.first?.midX ?? drag.location.x) + 6, y: drag.location.y - 18)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) { errorLine.padding(.bottom, 130) }
    }

    @ViewBuilder private var optionsButton: some View {
        if model.isBoss {
            Menu {
                Button("Game options") { page = .options }
                Button("Teams") { sheet = .teams }
            } label: {
                Text("Options").barText(12, .medium).padding(.horizontal, 14).frame(height: 30)
                    .barButtonBackground(.simple)
            }
        } else {
            BarHeaderButton("Options") { page = .options }
        }
    }

    // MARK: Map panel

    private var mapPanel: some View {
        let m = model.map
        let (title, version) = m?.titleParts ?? (model.battle.map, "")
        return HStack(alignment: .top, spacing: 12) {
            Minimap(map: m, url: m.flatMap { mm in model.gameData?.url(mm.images.minimap) }, boxes: model.battle.startBoxes)
                .frame(width: 168)
                .frame(maxHeight: 150)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).barText(15, .heading).lineLimit(2).minimumScaleFactor(0.8)
                if !version.isEmpty { Text(version).barText(11, .regular, Bar.grey).lineLimit(1) }
                Text([model.teamLine, m.map { "\($0.size.x) x \($0.size.z)" }].compactMap { $0 }.joined(separator: ", "))
                    .barText(11, .regular, Bar.grey).padding(.top, 4)
                Text(model.speed.line).barText(10.5, .regular, model.speed.full ? Bar.green : Bar.orange)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                if model.changedOptions > 0 {
                    Text("\(model.changedOptions) option\(model.changedOptions == 1 ? "" : "s") changed")
                        .barText(11, .regular, Bar.gold)
                        .onTapGesture { page = .options }
                }
                Spacer(minLength: 6)
                if model.isBoss {
                    BarButton("Change map", kind: .link, size: 12.5, height: 34) { page = .maps }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .barWindow(small: true)
    }

    // MARK: Teams

    private func teamBlock(_ block: TeamBlock) -> some View {
        let target = DropTarget.team(block.allyTeam)
        let showSlot = drag != nil && drag?.over == target && canDrop(drag!.member, on: target)
        return VStack(spacing: Bar.rowGap) {
            HStack(spacing: 8) {
                if let pve = block.pve {
                    BarIcon(pve == "RaptorsAI" ? .raptors : .scavengers, size: 18)
                    Text(model.pveTitle(pve).uppercased()).barText(12.5, .heading, Bar.heading)
                } else {
                    Text("TEAM \(block.allyTeam + 1)").barText(12.5, .heading, Bar.heading)
                    TeamSquare(allyTeam: block.allyTeam)
                }
                Spacer(minLength: 0)
                if block.pve == nil && block.freeSlots > 0 && model.mine != nil {
                    Button { sheet = .bots(block.allyTeam) } label: {
                        Text("Add bot").barText(11.5, .medium).padding(.horizontal, 16).frame(height: Bar.touch)
                    }
                    .buttonStyle(.bar(.simple, k: 0.8))
                }
            }
            .padding(.horizontal, 2)
            ForEach(block.members) { m in member(m) }
            if showSlot { DropSlot() }
            let free = block.freeSlots - (showSlot ? 1 : 0)
            if free > 0 { freeRow(free) }
        }
        .background(frameReader(target))
    }

    private var spectators: some View {
        let specs = model.layout.spectators
        let showSlot = drag != nil && drag?.over == .spectators && canDrop(drag!.member, on: .spectators)
        return VStack(spacing: Bar.rowGap) {
            BarHeading("Spectators", extra: "\(specs.count)")
            ForEach(specs) { u in member(.user(u)) }
            if showSlot { DropSlot(label: "Drop to spectate") }
            if specs.isEmpty && !showSlot {
                Text("Nobody watching").barText(11, .regular, Bar.dim)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 4).frame(height: 24)
            }
        }
        .padding(.top, 4)
        .background(frameReader(.spectators))
    }

    /// Free seats in one row, so a big room still fits a phone.
    private func freeRow(_ n: Int) -> some View {
        Text(n == 1 ? "Open seat" : "\(n) open seats").barText(11.5, .regular, Bar.dim)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
            .frame(height: Bar.rowHeight)
            .barButtonBackground(.simple, k: 0.9)
            .opacity(0.55)
    }

    private func frameReader(_ t: DropTarget) -> some View {
        GeometryReader { g in Color.clear.preference(key: DropFramesKey.self, value: [t: g.frame(in: .named("room"))]) }
    }

    private func row(_ m: RoomMember, lifted: Bool = false) -> some View {
        switch m {
        case .user(let u):
            return PlayerRow(name: u.user.name, rank: u.user.rank + 1, side: u.status.side, ready: u.isSpectator ? nil : u.status.ready,
                             boss: model.battle.bosses.contains(u.id), teamColour: u.isSpectator ? nil : Bar.team(u.status.allyTeam),
                             you: model.isMe(m), pc: u.user.isPC, dim: u.isSpectator && !lifted, lifted: lifted,
                             showHandle: model.canMove(m))
        case .bot(let b):
            let pve = RoomRules.isPvE(b)
            return PlayerRow(name: model.displayName(b), side: pve ? nil : b.status.side, ready: nil,
                             bot: model.profileLine(b) ?? "", teamColour: Bar.team(b.status.allyTeam), lifted: lifted,
                             showHandle: model.canMove(m), height: 40)
        }
    }

    private func member(_ m: RoomMember) -> some View {
        row(m)
            .opacity(drag?.member.id == m.id ? 0.35 : 1)
            .background(GeometryReader { g in Color.clear.onAppear { rowWidth = g.size.width } })
            .contentShape(Rectangle())
            .onTapGesture { sheet = .member(m.id) }
            .gesture(holdAndDrag(m))
    }

    private func holdAndDrag(_ m: RoomMember) -> some Gesture {
        LongPressGesture(minimumDuration: 0.3)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("room")))
            .onChanged { v in
                guard case .second(true, let d) = v else { return }
                if drag == nil {
                    guard model.canMove(m) else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    drag = Drag(member: m, location: d?.location ?? .zero, width: rowWidth)
                }
                guard let d else { return }
                drag?.location = d.location
                if hypot(d.translation.width, d.translation.height) > 8 { drag?.moved = true }
                let over = targets.first { $0.value.contains(d.location) }?.key
                if over != drag?.over {
                    if over != nil { UISelectionFeedbackGenerator().selectionChanged() }
                    drag?.over = over
                }
            }
            .onEnded { v in
                let state = drag
                drag = nil
                guard case .second(true, _) = v else { return }
                guard let state, state.moved else {
                    // Held and let go in place: the row's actions, as Chobby's right click.
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    sheet = .member(m.id)
                    return
                }
                guard let over = state.over, canDrop(m, on: over) else { return }
                Task {
                    switch over {
                    case .team(let t): await model.move(m, to: t)
                    case .spectators: await model.move(m, to: nil)
                    }
                }
            }
    }

    private func canDrop(_ m: RoomMember, on t: DropTarget) -> Bool {
        switch t {
        case .spectators: return m.user != nil && m.status.isPlayer
        case .team(let n):
            guard let block = model.layout.teams.first(where: { $0.allyTeam == n }), block.pve == nil else { return false }
            if m.status.isPlayer && m.status.allyTeam == n { return false }
            return block.freeSlots > 0
        }
    }

    // MARK: Chat and buttons

    private var chatStrip: some View {
        let last = model.chat.suffix(2)
        return VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(last)) { m in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if m.isSystem {
                        Text(m.text).barText(11.5, .regular, Bar.dim).lineLimit(1)
                    } else {
                        Text(m.from.name).barText(11.5, .regular, Bar.chatName(m.from.name))
                        Text(m.text).barText(11.5).lineLimit(1)
                    }
                }
            }
            Text(last.isEmpty ? "No messages yet. Tap to chat" : "Tap to chat").barText(10.5, .regular, Bar.dim)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .barPanel()
        .contentShape(Rectangle())
        .onTapGesture { model.env.openChat(.battle(model.battle.id)) }
        .padding(.top, 4)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            BarButton(model.amSpectator ? "Play" : "Spectate", kind: .simple, icon: .spectating, iconSize: 18,
                      size: 13, height: Bar.primaryTouch) {
                Task { await model.toggleSpectate() }
            }
            .frame(width: 118)
            .disabled(model.mine == nil)
            mainButton
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var mainButton: some View {
        if model.isBoss && (model.amReady || model.amSpectator || model.notReady.isEmpty) {
            BarButton("Start", kind: .link, size: 16, face: .heading, height: Bar.primaryTouch) {
                if model.notReady.isEmpty { Task { await model.start() } } else { sheet = .confirmStart }
            }
        } else if model.amSpectator {
            BarButton("Watching", kind: .default, size: 14, height: Bar.primaryTouch) {}
                .disabled(true)
        } else if case .downloading(let f) = model.mapState {
            // Chobby's download state: no Ready until the map is here.
            VStack(spacing: 4) {
                Text("Downloading map \(Int(f * 100))%").barText(12.5, .medium)
                BarProgress(fraction: f, height: 14)
            }
            .frame(height: Bar.primaryTouch)
        } else if case .failed(let why) = model.mapState {
            BarButton("Map failed: retry", kind: .negative, size: 13, height: Bar.primaryTouch) { model.retryMap() }
                .accessibilityHint(why)
        } else if model.amReady {
            BarButton("Ready", kind: .positive, icon: .ready(true), iconSize: 20, focused: true, size: 16, face: .heading,
                      height: Bar.primaryTouch) { Task { await model.toggleReady() } }
        } else {
            BarButton("Ready", kind: .positive, icon: .ready(true), iconSize: 20, size: 16, face: .heading,
                      height: Bar.primaryTouch) { Task { await model.toggleReady() } }
        }
    }

    @ViewBuilder private var errorLine: some View {
        if let e = model.error {
            Text(e).barText(11.5, .medium, Bar.red).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .barPanel(SkinColour(0.12, 0.05, 0.05, 0.92))
                .padding(.horizontal, Bar.margin)
                .transition(.opacity)
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        let close = { sheet = nil }
        switch s {
        case .bots(let t): BotSheet(model: model, allyTeam: t, onClose: close)
        case .teams: TeamBuilderSheet(model: model, onClose: close)
        case .member(let id):
            if let m = (model.layout.teams.flatMap(\.members) + model.layout.spectators.map { .user($0) })
                .first(where: { $0.id == id }) {
                MemberSheet(model: model, member: m, onClose: close)
            }
        case .confirmStart:
            BarSheet("Start now?", onCancel: close) {
                Text("Not ready: " + model.notReady.joined(separator: ", ")).barText(12.5, .regular, Bar.grey)
                HStack(spacing: 8) {
                    BarButton("Wait", height: Bar.primaryTouch, action: close)
                    BarButton("Start", kind: .link, size: 15, face: .heading, height: Bar.primaryTouch) {
                        sheet = nil
                        Task { await model.start(force: true) }
                    }
                }
            }
        }
    }
}

private struct DropFramesKey: PreferenceKey {
    static let defaultValue: [RoomScreen.DropTarget: CGRect] = [:]
    static func reduce(value: inout [RoomScreen.DropTarget: CGRect], nextValue: () -> [RoomScreen.DropTarget: CGRect]) {
        value.merge(nextValue()) { _, b in b }
    }
}
