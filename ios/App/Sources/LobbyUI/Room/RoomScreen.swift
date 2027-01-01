import BarContent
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
        case bots(Int), teams, member(String), confirmStart, confirmVote
        var id: String {
            switch self {
            case .bots(let t): return "bots\(t)"
            case .teams: return "teams"
            case .member(let m): return "m" + m
            case .confirmStart: return "start"
            case .confirmVote: return "vote"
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
    @State private var chatText = ""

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
            roomChatSwitch
            if model.showingChat {
                roomChat
                votePanel
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 10) {
                        mapPanel
                        ForEach(model.layout.teams) { block in teamBlock(block) }
                        spectators
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                }
                .scrollDisabled(drag != nil)
                touchPanel
                contentPanel
                TexturePanel()
                catchUpPanel
                votePanel
                chatStrip
                bottomBar
            }
        }
        .coordinateSpace(name: "room")
        .animation(.easeInOut(duration: 0.2), value: model.vote)
        .animation(.easeInOut(duration: 0.2), value: model.contentStage)
        .animation(.easeInOut(duration: 0.2), value: model.touchBlock)
        .animation(.easeInOut(duration: 0.2), value: model.voteResult?.text)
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
        .overlay(alignment: .bottom) { errorLine.padding(.bottom, model.vote == nil ? 130 : 250) }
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
                             you: model.isMe(m), pc: u.user.isPC, unsynced: u.status.sync == .unsynced, dim: u.isSpectator && !lifted, lifted: lifted,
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
        .onTapGesture { model.chatShown(true) }
        .padding(.top, 4)
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            BarButton(model.amSpectator ? "Play" : "Spectate", kind: .simple, icon: .spectating, iconSize: 16,
                      size: 12.5, height: Bar.primaryTouch) {
                Task { await model.toggleSpectate() }
            }
            .frame(width: 100)
            .disabled(model.mine == nil)
            if model.battle.inGame {
                // Chobby: while the room's game runs, Start reads Rejoin, for everyone. A
                // spectator watches; on BAR's lobby once the game and map are here.
                let title = model.amSpectator ? "WATCH" : "REJOIN"
                if model.content != .ready {
                    twoLine(icon: .runningBattle, title, model.watchPending ? "Starts after the download" : "After the download",
                            colour: Bar.white.opacity(0.5))
                        .barPanel()
                } else {
                    Button { Task { await model.rejoinGame() } } label: {
                        twoLine(icon: .runningBattle, title, model.gameAge.map { "Running \(Int($0 / 60)) min" } ?? "Game in progress",
                                colour: Bar.white)
                    }
                    .buttonStyle(.bar(.ready, focused: true))
                    .accessibilityHint(model.catchUpWarning ?? "")
                }
            } else if model.amSpectator {
                if model.isBoss { startButton } else {
                    BarButton("Watching", kind: .default, size: 14, height: Bar.primaryTouch) {}
                        .disabled(true)
                }
            } else {
                readyButton
                if model.isBoss { startButton } else { voteButton }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    /// Ready as BAR's lobby draws it: dark with the red cross while not ready, lit green
    /// with the check once ready. The map download takes its place until the map is here.
    @ViewBuilder private var readyButton: some View {
        if case .downloading(let f) = model.mapState {
            VStack(spacing: 4) {
                Text("Map \(Int(f * 100))%").barText(12, .medium)
                BarProgress(fraction: f, height: 14)
            }
            .frame(height: Bar.primaryTouch)
        } else if case .failed(let why) = model.mapState {
            BarButton("Map failed: retry", kind: .negative, size: 12, height: Bar.primaryTouch) { model.retryMap() }
                .accessibilityHint(why)
        } else if model.touchBlock != nil && !model.amReady {
            // Not playable by touch: the panel above says why; a tap says it again.
            Button { Task { await model.toggleReady() } } label: {
                twoLine(icon: .ready(false), "NOT READY", "Not playable by touch", colour: Bar.white.opacity(0.5))
            }
            .buttonStyle(.bar(.simple, focused: false))
            .accessibilityLabel("Not ready. Not playable by touch")
        } else if model.content != .ready && !model.amReady {
            // BAR's rooms: the game and map first (the panel above).
            twoLine(icon: .ready(false), "NOT READY", "After the download", colour: Bar.white.opacity(0.5))
                .barPanel()
        } else if model.textures != .ready && !model.amReady {
            // A phone without BC: the room's textures first (the panel above).
            let p = PhoneTextures.shared.progress
            twoLine(icon: .ready(false), "NOT READY",
                    model.textures == .checking ? "Checking textures" : "Preparing textures" + (p.map { " \(Int($0.fraction * 100))%" } ?? ""),
                    colour: Bar.white.opacity(0.5))
                .barPanel()
        } else {
            let on = model.amReady
            Button { Task { await model.toggleReady() } } label: {
                twoLine(icon: .ready(on), on ? "READY" : "NOT READY", on ? "Tap to unready" : "Tap when ready",
                        colour: on ? Color(r: 170, g: 255, b: 170) : Bar.white)
            }
            .buttonStyle(.bar(on ? .positive : .simple, focused: on))
            .animation(.easeOut(duration: 0.15), value: on)
            .accessibilityLabel(on ? "Ready. Tap to unready" : "Not ready. Tap when ready")
        }
    }

    /// The boss starts; with others not ready, Start asks once (force start).
    private var startButton: some View {
        let (ready, of) = model.readyCount
        return Button {
            if model.notReady.isEmpty { Task { await model.start() } } else { sheet = .confirmStart }
        } label: {
            twoLine("START", of == 0 ? "No players yet" : "\(ready) of \(of) ready", colour: Bar.white)
        }
        .buttonStyle(.bar(.link, focused: true))
    }

    /// A player who is not boss calls a vote to start (SPADS: !cv start).
    private var voteButton: some View {
        let open = model.vote != nil
        return Button {
            if model.notReady.isEmpty { Task { await model.callStartVote() } } else { sheet = .confirmVote }
        } label: {
            twoLine("VOTE START", open ? "Vote running" : "Call a vote", colour: Bar.white, subColour: Bar.white.opacity(0.85))
        }
        .buttonStyle(.bar(.ready, focused: !open))
        .disabled(open)
    }

    private func twoLine(icon: BarIconName? = nil, _ title: String, _ sub: String, colour: Color,
                         subColour: Color = Bar.grey) -> some View {
        HStack(spacing: 7) {
            if let icon { BarIcon(icon, size: 22) }
            VStack(alignment: icon == nil ? .center : .leading, spacing: -3) {
                Text(title).barText(14.5, .heading, colour).lineLimit(1).minimumScaleFactor(0.7)
                Text(sub).barText(9.5, .regular, subColour).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .frame(height: Bar.primaryTouch)
    }

    // MARK: Not playable by touch

    /// The room's options stop the phone's touch controls (lobby-ui.md, Not playable by
    /// touch): why, above the buttons; Ready is blocked. Watching still works.
    @ViewBuilder private var touchPanel: some View {
        if let why = model.touchBlock {
            HStack(spacing: 10) {
                BarIcon(.ready(false), size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(why.short).barText(13, .heading, Bar.orange).lineLimit(1)
                    Text(why.reason + ". You can still watch.").barText(10.5, .regular, Bar.grey).lineLimit(3)
                }
                Spacer(minLength: 0)
            }
            .contentWindow()
        }
    }

    // MARK: Watching a running game

    /// BAR's rooms: watching means catching up from the game's start; say how long when
    /// that is over a minute, or that it is not known (lobby-ui.md, Watch).
    @ViewBuilder private var catchUpPanel: some View {
        if let line = model.catchUpWarning {
            HStack(spacing: 10) {
                BarIcon(.runningBattle, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(line).barText(12.5, .heading, Bar.gold).lineLimit(2)
                    Text("The phone plays the game from its start, then shows it live").barText(10.5, .regular, Bar.grey)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .contentWindow()
        }
    }

    // MARK: BAR room download

    /// BAR's rooms: the room's game or map is not on the phone. Offer it, show it coming
    /// down from BAR's mirror with Cancel, or say why it failed with Retry.
    @ViewBuilder private var contentPanel: some View {
        switch model.content {
        case .ready:
            EmptyView()
        case .missing(let game, let map):
            HStack(spacing: 10) {
                BarIcon(.download, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(game && map ? "Game and map missing" : game ? "Game missing" : "Map missing")
                        .barText(13, .heading, Bar.gold).lineLimit(1)
                    Text("Needed to play or watch. From BAR's mirror").barText(10.5, .regular, Bar.grey)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                BarButton("Download", kind: .positive, size: 12.5, face: .heading, height: 38) { model.downloadContent() }
                    .frame(width: 112)
            }
            .contentWindow()
        case .downloading(let p):
            VStack(spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.phaseTitle(p)).barText(12.5, .heading, Bar.gold).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(Int(p.fraction * 100))%").barText(11.5, .medium)
                }
                BarProgress(fraction: p.fraction, height: 14)
                HStack(spacing: 8) {
                    Text(Self.phaseDetail(p)).barText(10.5, .regular, p.filesFailed > 0 ? Bar.orange : Bar.grey)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    BarButton("Cancel", kind: .simple, size: 11.5, height: 30) { model.cancelContent() }
                        .frame(width: 84)
                }
            }
            .contentWindow()
        case .failed(let why):
            HStack(spacing: 10) {
                BarIcon(.ready(false), size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Download failed").barText(13, .heading, Bar.red).lineLimit(1)
                    Text(why).barText(10.5, .regular, Bar.grey).lineLimit(3)
                }
                Spacer(minLength: 0)
                BarButton("Retry", kind: .negative, size: 12.5, face: .heading, height: 38) { model.downloadContent() }
                    .frame(width: 88)
            }
            .contentWindow()
        }
    }

    static func phaseTitle(_ p: OfficialProgress) -> String {
        switch p.phase {
        case .index, .package: return "Finding the game"
        case .map: return "Downloading the map"
        case .linking: return "Using game files already here"
        case .game: return "Downloading the game"
        case .done: return "Done"
        }
    }

    static func phaseDetail(_ p: OfficialProgress) -> String {
        switch p.phase {
        case .index, .package: return "Asking BAR's mirror"
        case .map: return "\(bytes(p.bytesDone)) of \(bytes(p.bytesTotal))"
        case .linking: return "\(p.filesDone.formatted()) of \(p.filesTotal.formatted()) files"
        case .game:
            var line = "\(p.filesDone.formatted()) of \(p.filesTotal.formatted()) files, \(bytes(p.bytesDone)) of about \(bytes(p.bytesTotal))"
            if p.filesFailed > 0 { line += ", \(p.filesFailed) failed" }
            return line
        case .done: return bytes(p.bytesDone)
        }
    }

    static func bytes(_ n: Int64) -> String {
        let mb = Double(n) / 1e6
        if mb >= 1000 { return String(format: "%.2f GB", mb / 1000) }
        return String(format: mb < 100 ? "%.1f MB" : "%.0f MB", mb)
    }

    // MARK: Votes

    /// The open vote (Chobby's vote window): what it is, who called it, the yes count
    /// against what passes it, time left, and Yes / No for players. Then the result for
    /// a few seconds.
    @ViewBuilder private var votePanel: some View {
        if let v = model.vote {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let left = max(0, Int(v.ends.timeIntervalSince(ctx.date).rounded()))
                VStack(spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(RoomRules.voteTitle(v.command)).barText(13, .heading, Bar.gold).lineLimit(1)
                        Text("by \(v.by)").barText(11, .regular, Bar.grey).lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(left) s").barText(11.5, .medium, left <= 10 ? Bar.orange : Bar.grey)
                    }
                    HStack(spacing: 8) {
                        BarProgress(fraction: Double(v.yes.count) / Double(max(v.need, 1)), height: 14,
                                    tint: SkinColour(0.2, 0.9, 0.3, 1))
                        Text("\(v.yes.count) of \(v.need) yes").barText(11.5, .medium)
                        if !v.no.isEmpty { Text("\(v.no.count) no").barText(11.5, .medium, Bar.red) }
                    }
                    if model.amPlayer {
                        HStack(spacing: 8) {
                            BarButton("Yes", kind: .positive, icon: .ready(true), iconSize: 18, focused: model.myVote == true,
                                      size: 13.5, face: .heading, height: 38) { Task { await model.vote(true) } }
                                .opacity(model.myVote == false ? 0.55 : 1)
                            BarButton("No", kind: .negative, icon: .ready(false), iconSize: 18, focused: model.myVote == false,
                                      size: 13.5, face: .heading, height: 38) { Task { await model.vote(false) } }
                                .opacity(model.myVote == true ? 0.55 : 1)
                        }
                        if let mine = model.myVote {
                            Text("You voted \(mine ? "yes" : "no"); tap the other to change").barText(10, .regular, Bar.dim)
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .barWindow(small: true)
                .padding(.top, 6)
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let r = model.voteResult {
            HStack(spacing: 8) {
                BarIcon(.ready(r.passed), size: 20)
                Text(r.text).barText(12.5, .medium, r.passed ? Bar.green : Bar.red).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .barWindow(small: true)
            .padding(.top, 6)
            .transition(.opacity)
        }
    }

    // MARK: Room | Chat

    /// BAR's lobby keeps the room's chat inside the room: switch, never leave.
    private var roomChatSwitch: some View {
        BarSegment(selection: Binding(get: { model.showingChat ? 1 : 0 }, set: { model.chatShown($0 == 1) }),
                   items: [(0, "Room", 0), (1, "Chat", model.unreadChat)],
                   countColour: Color(r: 255, g: 110, b: 110), height: 34, scrolls: false)
            .padding(.top, 8)
    }

    private var roomChat: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if model.chat.isEmpty {
                            Text("No messages yet").barText(11.5, .regular, Bar.dim).padding(.vertical, 6)
                        }
                        ForEach(model.chat) { m in MessageLine(message: m, mine: m.from.id == model.me?.id).id(m.id) }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .scrollIndicators(.hidden)
                .barPanel()
                .padding(.top, 8)
                .onChange(of: model.chat.count) {
                    if let last = model.chat.last { withAnimation { scroll.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            HStack(spacing: 6) {
                BarEditBox("Message the room", text: $chatText, size: 12.5) { sendChat() }
                    .frame(height: 40)
                Button { sendChat() } label: {
                    Text("Send").barText(12.5, .medium).frame(width: 66, height: 40)
                }
                .buttonStyle(.bar(.link, focused: true))
                .disabled(chatText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 8)
            .padding(.bottom, 4)
        }
    }

    private func sendChat() {
        let t = chatText
        chatText = ""
        Task { await model.say(t) }
    }

    @ViewBuilder private var errorLine: some View {
        if let e = model.error {
            Text(e).barText(11.5, .medium, Bar.red).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .barPanel(SkinColour(0.12, 0.05, 0.05, 0.92))
                .padding(.horizontal, Bar.margin)
                .transition(.opacity)
        } else if let n = model.notice {
            Text(n).barText(11.5, .medium, Bar.gold).multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .barPanel(SkinColour(0.10, 0.08, 0.03, 0.92))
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
        case .confirmVote:
            BarSheet("Vote to start now?", onCancel: close) {
                Text("Not ready: " + model.notReady.joined(separator: ", ")).barText(12.5, .regular, Bar.grey)
                HStack(spacing: 8) {
                    BarButton("Wait", height: Bar.primaryTouch, action: close)
                    BarButton("Call vote", kind: .ready, focused: true, size: 15, face: .heading, height: Bar.primaryTouch) {
                        sheet = nil
                        Task { await model.callStartVote(force: true) }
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

private extension View {
    /// The BAR room download panel's frame, as the vote panel's.
    func contentWindow() -> some View {
        padding(.horizontal, 12).padding(.vertical, 10)
            .barWindow(small: true)
            .padding(.top, 6)
    }
}
