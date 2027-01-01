import BarLobby
import SwiftUI

/// Home (mockup docs/img/lobby-2-home.png): the player and server, quick games against
/// BARb, the party, a few open rooms, friends online. The shell puts the tab bar under it.
struct HomeScreen: View {
    @Bindable var model: HomeModel

    var body: some View {
        BarScreen(background: .lobby) {
            HomeHeader(model: model)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if model.env.mode.canQuickPlay {
                        BarHeading("Play vs AI", extra: "one tap starts a game on the server")
                            .padding(.top, 14)
                        QuickGameStrip(model: model).padding(.top, 8)
                        DifficultyPicker(selection: $model.difficulty).padding(.top, 8)
                    }
                    BarButton("Skirmish on this phone", kind: .simple, icon: .battle, iconSize: 18, size: 12.5,
                              height: Bar.primaryTouch, action: model.env.openSkirmish)
                        .padding(.top, 10)
                    TexturePanel()
                    if let party = model.party {
                        BarHeading("Party").padding(.top, 14)
                        PartyStrip(party: party, me: model.me, invite: model.env.openFriends).padding(.top, 8)
                    }
                    BarHeading("Rooms", extra: model.rooms.isEmpty ? "none open" : "\(model.rooms.count) open") {
                        if model.env.mode.canCreateRooms {
                            Button { model.showCreate = true } label: {
                                Text("Create room").barText(12, .medium, Bar.link)
                                    .frame(minHeight: Bar.touch)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.top, 10)
                    VStack(spacing: 6) {
                        ForEach(model.homeRooms) { r in
                            RoomRow(room: r, model: model, warning: false) { Task { await model.join(r) } }
                        }
                    }
                    .padding(.top, 2)
                    let online = model.friendsOnline
                    if !online.isEmpty {
                        BarHeading("Friends online", extra: "\(online.count)").padding(.top, 14)
                        WrapLayout(spacing: 6) {
                            ForEach(online) { f in
                                FriendChip(name: f.user.name, rank: f.user.rank + 1, presence: f.user.barPresence) {
                                    if f.user.battleID != nil, !f.user.inGame { Task { await model.joinFriend(f) } }
                                    else { model.env.openFriends() }
                                }
                            }
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(.bottom, 16)
            }
            .refreshable { await model.refresh() }
        }
        .overlay(alignment: .bottom) { BusyLine(text: model.busy) }
        .overlay { if model.showCreate { CreateRoomSheet(model: model, shown: $model.showCreate) } }
        .task { model.start() }
    }
}

/// Top bar: BAR's logo, the server and how many are online; the player's rank, name and
/// state (Chobby's user status panel); the settings gear.
struct HomeHeader: View {
    var model: HomeModel

    var body: some View {
        BarHeader("BEYOND ALL REASON", sub: model.serverLine) {
            BarArt.image("logo/logo.png").aspectRatio(contentMode: .fit).frame(width: 36, height: 36)
        } trailing: {
            if let me = model.me {
                BarIcon(.rank(me.rank + 1), size: 22)
                VStack(alignment: .trailing, spacing: -2) {
                    Text(me.name).barText(13, .medium).lineLimit(1)
                    Text(model.stateLine).barText(10.5, .regular, model.stateColour)
                }
            }
            Button(action: model.env.openSettings) {
                BarIcon(.settings, size: 20).frame(width: 34, height: 34)
            }
            .buttonStyle(.bar(.simple, k: 0.85))
        }
    }
}

extension HomeModel {
    var stateLine: String {
        switch connection {
        case .online: return current != nil ? "In a room" : "Online"
        case .connecting: return "Connecting"
        case .signedOut: return "Signed out"
        case .offline: return "Offline"
        }
    }
    var stateColour: Color {
        switch connection {
        case .online: return Bar.green
        case .connecting: return Bar.orange
        default: return Bar.red
        }
    }
}

extension User {
    /// Chobby's presence icon for this user.
    var barPresence: BarPresence {
        switch presence {
        case .offline: return .offline
        case .lobby: return .online
        case .away: return .away
        case .inRoom: return .inRoom
        case .playing: return .playing
        }
    }
}

// MARK: Quick games

/// Chobby's skirmish game types, scrolled sideways. Tap starts; a long press opens the
/// room first.
struct QuickGameStrip: View {
    var model: HomeModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuickGame.allCases) { g in
                    QuickGameCard(game: g, busy: model.busy != nil)
                        .onTapGesture { Task { await model.quickPlay(g) } }
                        .onLongPressGesture(minimumDuration: 0.45) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            Task { await model.quickPlay(g, open: true) }
                        }
                }
            }
            .padding(.horizontal, Bar.margin)
        }
        .padding(.horizontal, -Bar.margin)
    }
}

struct QuickGameCard: View {
    var game: QuickGame
    var busy: Bool

    private var picture: String { "gametype/" + ["1v1", "2v2", "3v3", "raptors", "scavengers"][QuickGame.allCases.firstIndex(of: game)!] + ".jpg" }
    private var icon: BarIconName {
        switch game {
        case .oneVsOne: return .file("images/startboxsplit_c1.png")
        case .twoVsTwo: return .file("images/startboxsplit_c.png")
        case .threeVsThree: return .file("images/startboxsplit_3v3.png")
        case .raptors: return .raptors
        case .scavengers: return .scavengers
        }
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            BarArt.image(picture).aspectRatio(contentMode: .fill)
                .frame(width: 160, height: 104).clipped()
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom))
                .clipShape(RoundedRectangle(cornerRadius: 5))
            HStack(spacing: 8) {
                BarIcon(icon, size: 26)
                VStack(alignment: .leading, spacing: -2) {
                    Text(game.title).barText(15, .heading)
                    Text(game.subtitle).barText(10.5, .regular, Color(r: 220, g: 220, b: 220)).lineLimit(1)
                }
            }
            .padding(.leading, 6).padding(.bottom, 6)
        }
        .padding(4)
        .frame(width: 168, height: 112)
        .barButtonBackground(.link, k: 1.0)
        .opacity(busy ? 0.6 : 1)
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(game.title), \(game.subtitle)")
    }
}

/// Chobby's five difficulties with its rank icons; remembered between launches.
struct DifficultyPicker: View {
    @Binding var selection: QuickDifficulty
    private let ranks = [1, 2, 3, 6, 8]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(QuickDifficulty.allCases) { d in
                let on = d == selection
                Button { selection = d } label: {
                    VStack(spacing: 1) {
                        BarIcon(.rank(ranks[d.rawValue]), size: 15)
                        Text(d.title).barText(10, .medium, on ? Bar.white : Bar.grey).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity).frame(height: 36)
                }
                .buttonStyle(.bar(on ? .default : .simple, focused: on, k: 0.9))
            }
        }
    }
}

// MARK: Party

/// Members with rank and state, and Invite. Shown only in a party.
struct PartyStrip: View {
    var party: Party
    var me: User?
    var invite: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(party.members) { u in
                        HStack(spacing: 6) {
                            BarIcon(.rank(u.rank + 1), size: 24)
                            VStack(alignment: .leading, spacing: -2) {
                                Text(u.name).barText(13, .medium).lineLimit(1)
                                Text(u.id == party.leader ? "leader" : stateLine(u)).barText(10, .regular, Bar.grey)
                            }
                        }
                    }
                    ForEach(party.invited) { u in
                        HStack(spacing: 6) {
                            BarIcon(.rank(u.rank + 1), size: 24, alpha: 0.5)
                            VStack(alignment: .leading, spacing: -2) {
                                Text(u.name).barText(13, .medium, Bar.dim).lineLimit(1)
                                Text("invited").barText(10, .regular, Bar.dim)
                            }
                        }
                    }
                }
            }
            BarButton("Invite", kind: .link, icon: .partyInvite, iconSize: 18, size: 12, height: 32, action: invite)
                .frame(width: 92)
        }
        .padding(.horizontal, 12)
        .frame(height: 62)
        .barWindow(small: true)
        .padding(.horizontal, -2)
    }

    private func stateLine(_ u: User) -> String {
        switch u.presence {
        case .offline: return "offline"
        case .away: return "away"
        case .playing: return "playing"
        case .inRoom: return "in a room"
        case .lobby: return "online"
        }
    }
}

/// "Starting 2v2" while a quick game or a room is being set up.
struct BusyLine: View {
    var text: String?
    var body: some View {
        if let text, !text.isEmpty {
            HStack(spacing: 8) {
                ProgressView().tint(Bar.focus).scaleEffect(0.8)
                Text(text).barText(12, .medium)
            }
            .padding(.horizontal, 16).frame(height: 38)
            .barWindow(small: true)
            .padding(.bottom, 12)
            .transition(.opacity)
        }
    }
}

/// Chips that wrap onto new lines (friends online).
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > 0, x + z.width > w { x = 0; y += line + spacing; line = 0 }
            x += z.width + spacing; line = max(line, z.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, w), height: y + line)
    }

    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, line: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > b.minX, x + z.width > b.maxX { x = b.minX; y += line + spacing; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing; line = max(line, z.height)
        }
    }
}
