import BarLobby
import SwiftUI

/// The Friends tab (mockup docs/img/lobby-7-friends-invite.png): the party when in one,
/// requests, friends online and offline with presence, and everyone else on the server
/// to add. The shell puts the tab bar under it.
struct FriendsScreen: View {
    var model: SocialModel
    /// The friend whose actions sheet is open.
    @State private var picked: User?

    var body: some View {
        let onlineCount = model.online.count
        let total = onlineCount + model.offline.count
        ScrollViewReader { scroll in
            VStack(spacing: 0) {
                BarHeader("Friends", sub: "\(onlineCount) of \(total) online", leading: { EmptyView() }) {
                    BarButton("Add friend", kind: .link, size: 11.5, height: 30) {
                        withAnimation { scroll.scrollTo("server", anchor: .top) }
                    }
                    .frame(width: 96)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if let p = model.party { PartySection(model: model, party: p).padding(.bottom, 8) }
                        if !model.requests.isEmpty {
                            BarHeading("Requests", extra: "\(model.requests.count)")
                            ForEach(model.requests) { f in RequestRow(model: model, user: f.user) }
                            Spacer().frame(height: 8)
                        }
                        if !model.online.isEmpty {
                            BarHeading("Online", extra: "\(onlineCount)")
                            ForEach(model.online) { f in
                                FriendRow(model: model, user: f.user) { picked = f.user }
                            }
                            Spacer().frame(height: 8)
                        }
                        if !model.offline.isEmpty {
                            BarHeading("Offline", extra: "\(model.offline.count)")
                            ForEach(model.offline) { f in
                                OfflineRow(model: model, user: f.user) { picked = f.user }
                            }
                            Spacer().frame(height: 8)
                        }
                        if !model.sent.isEmpty {
                            BarHeading("Asked", extra: "\(model.sent.count)")
                            ForEach(model.sent) { f in SentRow(model: model, user: f.user) }
                            Spacer().frame(height: 8)
                        }
                        BarHeading("On the server", extra: "add by name").id("server")
                        if model.strangers.isEmpty {
                            Text("Everyone on the server is a friend.").barText(11, .regular, Bar.grey)
                                .padding(.horizontal, 2)
                        }
                        ForEach(model.strangers) { u in StrangerRow(model: model, user: u) }
                    }
                    .padding(.top, 12)
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.hidden)
            }
        }
        .overlay {
            if let u = picked {
                FriendActions(model: model, user: u) { picked = nil }
            }
        }
        .onChange(of: onlineCount, initial: true) {
            // Test hook (the Simulator takes no taps): `-BarTestFriendSheet <name>` opens that
            // online friend's sheet once they are listed.
            guard picked == nil, let name = UserDefaults.standard.string(forKey: "BarTestFriendSheet"),
                  let f = model.online.first(where: { $0.user.name == name }) else { return }
            picked = f.user
        }
    }
}

// MARK: - Rows

extension BarPresence {
    /// Chobby's icon for a lobby user's presence.
    init(_ u: User) {
        switch u.presence {
        case .offline: self = .offline
        case .lobby: self = .online
        case .away: self = .away
        case .inRoom: self = .inRoom
        case .playing: self = .playing
        }
    }
}

/// Rank picture with the presence icon at its lower right, from a lobby user.
private struct UserIcon: View {
    var user: User
    var presence = true
    var dim = false
    var body: some View {
        RankPresenceIcon(rank: user.rank + 1, presence: presence ? BarPresence(user) : nil, alpha: dim ? 0.5 : 1)
            .frame(width: 30, alignment: .leading)
    }
}

private struct NameLines: View {
    var name: String
    var line: String?
    var pc = false
    var nameColour = Bar.white
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text(name).barText(13, .medium, nameColour).lineLimit(1)
                if pc { Text("PC").barText(9.5, .medium, Bar.pc) }
            }
            if let line { Text(line).barText(10.5, .regular, Bar.grey).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .padding(.leading, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RequestRow: View {
    var model: SocialModel
    var user: User
    var body: some View {
        BarListRow(height: 48) {
            UserIcon(user: user, presence: false)
            NameLines(name: user.name, line: SocialModel.identity(user))
            BarButton("Accept", kind: .positive, focused: true, size: 11, height: 30) {
                Task { await model.answerFriend(user.id, accept: true) }
            }
            .frame(width: 64)
            BarButton("Ignore", kind: .negative, size: 11, height: 30) {
                Task { await model.answerFriend(user.id, accept: false) }
            }
            .frame(width: 58).padding(.leading, 6)
        }
    }
}

private struct FriendRow: View {
    var model: SocialModel
    var user: User
    var tap: () -> Void
    var body: some View {
        BarListRow(height: 48) {
            UserIcon(user: user)
            NameLines(name: user.name, line: model.presenceLine(user), pc: user.isPC)
            actionButton
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
    }

    @ViewBuilder private var actionButton: some View {
        switch model.action(for: user) {
        case .join(let b):
            BarButton("Join", kind: .link, size: 11.5, height: 30) { Task { await model.join(b) } }.frame(width: 68)
        case .watch(let b):
            BarButton("Watch", size: 11.5, height: 30) { Task { await model.join(b) } }.frame(width: 68)
        case .invite:
            // In the lobby: the bright action button; away: the plain one (mockup 7).
            BarButton("Invite", kind: user.away ? .simple : .link, size: 11.5, height: 30) {
                Task { await model.invite(user) }
            }
            .frame(width: 68)
        case .none:
            EmptyView()
        }
    }
}

private struct OfflineRow: View {
    var model: SocialModel
    var user: User
    var tap: () -> Void
    var body: some View {
        BarListRow(height: 42) {
            UserIcon(user: user, dim: true)
            NameLines(name: user.name, line: nil, nameColour: Color(r: 170, g: 170, b: 170))
            Text(model.presenceLine(user)).barText(10.5, .regular, Color(r: 140, g: 140, b: 140)).padding(.trailing, 4)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
    }
}

private struct SentRow: View {
    var model: SocialModel
    var user: User
    var body: some View {
        BarListRow(height: 42) {
            UserIcon(user: user, presence: false)
            NameLines(name: user.name, line: "Request sent")
            BarButton("Cancel", size: 11, height: 30) { Task { await model.removeFriend(user.id) } }.frame(width: 64)
        }
    }
}

private struct StrangerRow: View {
    var model: SocialModel
    var user: User
    var body: some View {
        BarListRow(height: 48) {
            UserIcon(user: user, presence: false)
            NameLines(name: user.name, line: SocialModel.identity(user))
            BarButton("Add", kind: .link, icon: .partyInvite, iconSize: 15, size: 11.5, height: 30) {
                Task { await model.addFriend(user) }
            }
            .frame(width: 68)
        }
    }
}

// MARK: - Party

/// The party: members with rank and state, Invite (scrolls to friends), Leave. Home shows
/// the same panel (PartyPanel).
private struct PartySection: View {
    var model: SocialModel
    var party: Party
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BarHeading("Party", extra: party.leader == model.me?.id ? "you lead" : "led by \(model.name(party.leader))")
            PartyPanel(model: model, party: party)
        }
    }
}

/// Members as chips, invited ones dimmed, and Leave. For Home's party block as well.
struct PartyPanel: View {
    var model: SocialModel
    var party: Party
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowRow(spacing: 4) {
                ForEach(party.members) { u in chip(u, invited: false) }
                ForEach(party.invited) { u in chip(u, invited: true) }
            }
            HStack(spacing: 6) {
                if let b = model.battle, model.leadsParty {
                    Text("The party follows you into \(b.title)").barText(10.5, .regular, Bar.grey).lineLimit(1)
                } else if !model.leadsParty {
                    Text("Follows \(model.name(party.leader)) into rooms").barText(10.5, .regular, Bar.grey).lineLimit(1)
                }
                Spacer(minLength: 0)
                BarButton("Leave", kind: .negative, size: 11, height: 30) { Task { await model.leaveParty() } }
                    .frame(width: 64)
            }
        }
        .padding(10)
        .barPanel()
    }

    private func chip(_ u: User, invited: Bool) -> some View {
        HStack(spacing: 5) {
            BarIcon(.rank(u.rank + 1), size: 16, alpha: invited ? 0.5 : 1)
            Text(u.name).barText(11.5, .medium, invited ? Bar.dim : Bar.white)
            if u.id == party.leader { BarIcon(.boss, size: 12) }
            if invited { Text("invited").barText(9.5, .regular, Bar.dim) }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .barButtonBackground(.simple, k: 0.85)
    }
}

/// Lays children left to right and wraps, for chips.
struct FlowRow: Layout {
    var spacing: CGFloat = 4
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > 0, x + z.width > w { y += line + spacing; x = 0; line = 0 }
            x += z.width + spacing; line = max(line, z.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + line)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, line: CGFloat = 0
        for s in subviews {
            let z = s.sizeThatFits(.unspecified)
            if x > b.minX, x + z.width > b.maxX { y += line + spacing; x = b.minX; line = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(z))
            x += z.width + spacing; line = max(line, z.height)
        }
    }
}

// MARK: - A friend's actions

/// Tap on a friend: message, invite, join or watch, remove (a skin dialog, not a system menu).
private struct FriendActions: View {
    var model: SocialModel
    var user: User
    var close: () -> Void
    @State private var confirmRemove = false

    var body: some View {
        BarSheet(user.name, onCancel: close) {
            HStack(spacing: 8) {
                UserIcon(user: user)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.presenceLine(user)).barText(11.5, .regular, Bar.grey)
                    Text(SocialModel.identity(user)).barText(10.5, .regular, Bar.dim)
                }
            }
            VStack(spacing: 6) {
                BarButton("Message", kind: .link, height: 40) {
                    let t = model.openDirect(user.id)
                    close()
                    model.env.openChat(t)
                }
                switch model.action(for: user) {
                case .join(let b): BarButton("Join their room", height: 40) { close(); Task { await model.join(b) } }
                case .watch(let b): BarButton("Watch their game", height: 40) { close(); Task { await model.join(b) } }
                case .invite:
                    BarButton(model.battle != nil ? "Invite to your room" : "Invite to party", height: 40) {
                        close(); Task { await model.invite(user) }
                    }
                case .none: EmptyView()
                }
                BarButton(confirmRemove ? "Tap again to remove" : "Remove friend", kind: .negative, height: 40) {
                    if confirmRemove { close(); Task { await model.removeFriend(user.id) } } else { confirmRemove = true }
                }
            }
        }
    }
}
