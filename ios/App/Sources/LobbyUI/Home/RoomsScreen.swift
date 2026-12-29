import BarLobby
import SwiftUI

/// The Rooms tab (lobby-design.md, Rooms list): every open room, filter chips, a search,
/// and the slowest-player warning on rooms this phone is not rated for.
struct RoomsScreen: View {
    @Bindable var model: HomeModel
    @State private var asking: Room?

    var body: some View {
        let shown = model.filteredRooms
        BarScreen(background: .lobby) {
            BarHeader("Rooms", sub: subLine(shown.count), trailing: {
                if model.env.mode.canCreateRooms {
                    BarHeaderButton("Create", kind: .link) { model.showCreate = true }
                }
            })
            BarEditBox("Search rooms, maps, players", text: $model.filter.search).padding(.top, 10)
            RoomFilterChips(filter: $model.filter).padding(.top, 8)
            ScrollViewReader { scroll in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(shown) { r in
                            RoomRow(room: r, model: model, warning: true, pickMap: { model.filter.map = r.summary.map }) {
                                if r.summary.passworded && r.joinAs == .player { asking = r }
                                else { Task { await model.join(r) } }
                            }
                        }
                        if shown.isEmpty { EmptyRooms(model: model) }
                        if model.env.mode == .official {
                            Text("BAR does not say who is in other rooms. Join one to see.")
                                .barText(12, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 4)
                        }
                    }
                    .padding(.top, 8).padding(.bottom, 16)
                    Color.clear.frame(height: 1).id("end")
                }
                .refreshable { await model.refresh() }
                .task {
                    // Test hook, as the Simulator takes no swipes: the list's end, a few seconds in.
                    guard UserDefaults.standard.bool(forKey: "BarTestRoomsEnd") else { return }
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    scroll.scrollTo("end", anchor: .bottom)
                }
            }
        }
        .overlay(alignment: .bottom) { BusyLine(text: model.busy) }
        .overlay { if model.showCreate { CreateRoomSheet(model: model, shown: $model.showCreate) } }
        .overlay {
            if let r = asking { PasswordSheet(room: r, model: model) { asking = nil } }
        }
        .task { model.start() }
    }

    private func subLine(_ shown: Int) -> String {
        let all = model.rooms.count, running = model.rooms.filter(\.summary.inGame).count
        var base = "\(all) open" + (running > 0 ? ", \(running) running" : "")
        // BAR's lobby (mockup lobby-signin-6): which server, then the counts.
        if model.env.mode == .official { base = "\(model.env.serverName), \(all) open" }
        // Rooms on another engine than the phone's are left out, as Chobby does.
        if model.hiddenRooms > 0 { base += ", \(model.hiddenRooms) on other engines hidden" }
        return shown == all ? base : base + ", \(shown) shown"
    }
}

/// Filter chips in one sideways row: Fits a phone first, then size, kind, ranked, the
/// hiding toggles, and the map when one is picked (tap to clear).
struct RoomFilterChips: View {
    @Binding var filter: RoomFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                if let map = filter.map {
                    chip(map + "  \u{00D7}", on: true) { filter.map = nil }
                }
                chip("Fits a phone", on: filter.fitsPhone) { filter.fitsPhone.toggle() }
                ForEach(RoomFilter.Size.allCases, id: \.self) { s in
                    chip(s.label, on: filter.sizes.contains(s)) { toggle(&filter.sizes, s) }
                }
                ForEach(RoomKind.allCases, id: \.self) { k in
                    chip(k.label, on: filter.kinds.contains(k)) { toggle(&filter.kinds, k) }
                }
                chip(filter.ranked == .any ? "Ranked or not" : filter.ranked.label, on: filter.ranked != .any) {
                    filter.ranked = filter.ranked == .any ? .unranked : filter.ranked == .unranked ? .ranked : .any
                }
                chip("Hide locked", on: filter.hideLocked) { filter.hideLocked.toggle() }
                chip("Hide running", on: filter.hideRunning) { filter.hideRunning.toggle() }
                chip("Friends first", on: filter.friendsFirst) { filter.friendsFirst.toggle() }
            }
            .padding(.horizontal, Bar.margin)
        }
        .padding(.horizontal, -Bar.margin)
    }

    private func toggle<T: Hashable>(_ s: inout Set<T>, _ v: T) {
        if s.contains(v) { s.remove(v) } else { s.insert(v) }
    }

    private func chip(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).barText(12, .medium, on ? Bar.white : Bar.grey).lineLimit(1)
                .padding(.horizontal, 11).frame(height: 32)
        }
        .buttonStyle(.bar(on ? .default : .simple, focused: on, k: 0.85))
    }
}

/// One room: minimap, title, map, who runs it, state icon, players n of max. In the
/// Rooms tab, a fourth line warns when this phone may set the game's pace, and tapping
/// the minimap shows only that map's rooms.
struct RoomRow: View {
    var room: Room
    var model: HomeModel
    var warning: Bool
    var pickMap: (() -> Void)? = nil
    var action: () -> Void

    var body: some View {
        let s = room.summary
        // Not playable by touch outranks the pace warning on the fourth line.
        let blocked = room.extras.touchBlock
        let slow = warning && blocked == nil ? model.paceWarning(room) : nil
        BarListRow(height: slow == nil && blocked == nil ? 62 : 76, action: action) {
            mapPicture(s.map)
                .onTapGesture { pickMap?() }
            VStack(alignment: .leading, spacing: 0) {
                Text(s.title).barText(14, .medium).lineLimit(1)
                Text(s.map).barText(11, .regular, Bar.grey).lineLimit(1)
                Text(whoLine).barText(10, .regular, Bar.dim).lineLimit(1)
                if let blocked {
                    Text(blocked.short).barText(10, .regular, Bar.orange).lineLimit(1)
                }
                if let slow {
                    Text("Your phone may slow this: \(slow)").barText(10, .regular, Bar.orange).lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(.leading, 9)
            Spacer(minLength: 6)
            if model.env.mode == .official {
                officialColumn(s)
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    HStack(spacing: 4) {
                        if s.passworded { BarIcon(.key, size: 16) }
                        if s.locked { BarIcon(.lock, size: 16) }
                        BarIcon(stateIcon, size: 22)
                    }
                    HStack(spacing: 8) {
                        if s.inGame {
                            TimelineView(.periodic(from: .now, by: 1)) { _ in
                                Text(runningLine).barText(10.5, .regular, Bar.orange)
                            }
                        }
                        HStack(spacing: 2) {
                            // BAR's lobby may not say who is in other rooms: "?" rather than 0.
                            Text("\(s.playersKnown ? String(s.players) : "?")/\(s.maxPlayers)").barText(13, .medium)
                            if s.spectators > 0 { Text("+\(s.spectators)").barText(10, .regular, Bar.grey) }
                        }
                    }
                }
            }
        }
        .accessibilityHint(room.actionLabel)
    }

    /// BAR's lobby (mockup lobby-signin-6): open or the running time, the key and state
    /// icons; below, who is watching and the room's shape, as BAR does not say who plays.
    private func officialColumn(_ s: BattleSummary) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 6) {
                if s.inGame {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(runningLine).barText(11.5, .regular, Bar.orange)
                    }
                } else {
                    Text("open").barText(12, .medium, Bar.green)
                }
                if s.passworded { BarIcon(.key, size: 18) }
                if s.locked { BarIcon(.lock, size: 16) }
                BarIcon(stateIcon, size: 22)
            }
            HStack(spacing: 3) {
                if s.spectators > 0 {
                    BarIcon(.spectating, size: 16, alpha: 0.85)
                    Text("\(s.spectators)").barText(12.5, .medium, Bar.grey).padding(.trailing, 7)
                }
                Text(room.shape).barText(16, .heading)
            }
        }
    }

    @ViewBuilder private func mapPicture(_ name: String) -> some View {
        if let m = model.map(named: name) {
            Minimap(map: m, url: model.thumbURL(for: name), numbers: false).frame(width: 48, height: 48)
        } else {
            BarIcon(.file("images/minimapnotfound.png"), size: 48)
        }
    }

    private var stateIcon: BarIconName {
        switch room.extras.pve {
        case .raptors: return .raptors
        case .scavengers: return .scavengers
        case nil: return room.summary.inGame ? .runningBattle : .battle
        }
    }

    private var whoLine: String {
        let who = room.extras.bossNames.first.map { "boss \($0)" } ?? "host \(room.summary.founderName)"
        var parts = [who, room.extras.ranked ? "ranked" : "unranked"]
        if !room.extras.friendNames.isEmpty { parts.append("with " + room.extras.friendNames.joined(separator: ", ")) }
        return parts.joined(separator: ", ")
    }

    private var runningLine: String {
        guard let t = room.extras.startedAt else { return "in game" }
        let s = max(0, Int(Date().timeIntervalSince(t)))
        return String(format: "in game %d:%02d", s / 60, s % 60)
    }
}

struct EmptyRooms: View {
    var model: HomeModel
    var body: some View {
        VStack(spacing: 10) {
            Text(model.rooms.isEmpty ? "No rooms open" : "No rooms match these filters").barText(13, .medium, Bar.grey)
            if !model.rooms.isEmpty {
                BarButton("Clear filters", height: 34) {
                    var f = RoomFilter()
                    f.fitsPhone = false
                    model.filter = f
                }
                .frame(width: 140)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 24)
    }
}

// MARK: Create room

/// Create room (lobby-design.md, Flows): a name and who may join. It takes a free
/// autohost and claims it with !boss. On BAR's server only that: its rooms keep their
/// titles and take no password from the phone.
struct CreateRoomSheet: View {
    var model: HomeModel
    @Binding var shown: Bool
    @State private var title = ""
    @State private var usePassword = false
    @State private var password = ""

    var body: some View {
        BarSheet("Create room", onCancel: { shown = false }) {
            Text("Takes a free autohost on \(model.env.serverName) and makes you its boss.")
                .barText(11, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true)
            if model.env.mode.canNameRooms {
                Text("Name").barText(11, .regular, Bar.grey).padding(.top, 4)
                BarEditBox(defaultTitle, text: $title)
            }
            if model.env.mode.canSetRoomPassword {
                HStack(spacing: 4) {
                    accessButton("Anyone", on: !usePassword) { usePassword = false }
                    accessButton("Password", on: usePassword) { usePassword = true }
                }
                .padding(.top, 4)
                if usePassword { BarEditBox("Password", text: $password) }
            } else {
                Text("The room keeps its autohost's title and is open to anyone. Set the map, teams and options inside.")
                    .barText(11, .regular, Bar.grey).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
            BarButton("Create", kind: .positive, size: 14, height: Bar.primaryTouch) {
                let t = title.trimmingCharacters(in: .whitespaces)
                let access: HomeModel.RoomAccess = usePassword && !password.isEmpty ? .password(password) : .open
                shown = false
                Task { await model.createRoom(title: t.isEmpty ? defaultTitle : t, access: access) }
            }
            .padding(.top, 6)
            .disabled(model.busy != nil || (usePassword && password.isEmpty))
        }
    }

    private var defaultTitle: String { "\(model.me?.name ?? "My")'s room" }

    private func accessButton(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).barText(12, .medium, on ? Bar.white : Bar.grey).frame(maxWidth: .infinity).frame(height: 32)
        }
        .buttonStyle(.bar(on ? .default : .simple, focused: on, k: 0.85))
    }
}

/// A passworded room asks once before joining as a player.
struct PasswordSheet: View {
    var room: Room
    var model: HomeModel
    var done: () -> Void
    @State private var password = ""

    var body: some View {
        BarSheet(room.summary.title, onCancel: done) {
            Text("This room has a password.").barText(11, .regular, Bar.grey)
            BarEditBox("Password", text: $password) { join() }
            BarButton("Join", kind: .positive, size: 14, height: Bar.primaryTouch) { join() }
                .disabled(password.isEmpty)
        }
    }

    private func join() {
        let pw = password
        done()
        Task { await model.join(room, password: pw) }
    }
}
