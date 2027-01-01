import BarLobby
import SwiftUI
import UIKit

/// The lobby's UIKit root: hosts the SwiftUI lobby in portrait and hands over to the game
/// screen (landscape) when a game starts. After the game the app comes back here.
final class LobbyRootViewController: ShellViewController {
    /// The old join screen was opened (debug): after a game, go back to it, not the lobby.
    static var debugJoin = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        BarArt.registerFonts()
        _ = RuntimeArt.needed   // points BarArt at fetched art before the first draw
        let app = LobbyApp.shared
        app.host = self
        let hosting = UIHostingController(rootView: LobbyRootView().environment(app))
        hosting.view.backgroundColor = .black
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hosting.didMove(toParent: self)
        // Test hook: `-BarLink bar://rooms` follows a link once the lobby is up, as a tap
        // would (simctl openurl asks for confirmation, which a script cannot give).
        if let l = UserDefaults.standard.string(forKey: "BarLink"), let u = URL(string: l), let link = DeepLink(url: u) {
            app.handle(link)
        }
    }

    func startGame(_ launch: EngineLaunch) {
        LobbyRootViewController.debugJoin = false
        swap(to: GameViewController(launch: launch))
    }

    /// The hidden join screen: host, port, name, Join. Kept for tests and for joining a
    /// host the lobby does not know.
    func showDebugJoin() {
        LobbyRootViewController.debugJoin = true
        swap(to: JoinViewController(game: GameInfo.load()))
    }

    /// Where the game screen goes when the engine exits.
    static func afterGame(_ code: Int32) -> ShellViewController {
        if debugJoin { return JoinViewController(game: GameInfo.load(), ended: code) }
        LobbyApp.shared.gameOver(code)
        return LobbyRootViewController()
    }
}

struct LobbyRootView: View {
    @Environment(LobbyApp.self) private var app

    var body: some View {
        ZStack {
            switch app.phase {
            case .launching: LaunchScreen().transition(.opacity)
            case .lobby: LobbyMainView().transition(.opacity)
            case .offline:
                SkirmishScreen(model: app.skirmish, offline: true, onBack: {}, onOnline: { app.goOnline() })
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.phase)
        // Drawn again from the top once BAR's art is fetched (RuntimeArt).
        .id(app.artVersion)
        .preferredColorScheme(.dark)
        .onOpenURL { url in
            if let l = DeepLink(url: url) { app.handle(l) }
        }
    }
}

/// Tabs, the pages over them, and the notice line.
struct LobbyMainView: View {
    @Environment(LobbyApp.self) private var app

    var body: some View {
        @Bindable var app = app
        ZStack {
            tabContent(app.tab)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 6) {
                        backToRoom
                        BarTabBar(selection: $app.tab, badges: [.friends: app.social.friendsBadge, .chat: app.social.chatBadge])
                    }
                    .padding(.horizontal, Bar.margin)
                }
                .inviteBanner(app.social)
            ForEach(Array(app.pages.enumerated()), id: \.element) { _, page in
                pageView(page).transition(.move(edge: .trailing))
            }
            if let n = app.notice {
                VStack {
                    Text(n).barText(12.5, .medium).multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .barWindow(small: true)
                        .padding(.horizontal, Bar.margin - 4)
                        .onTapGesture { app.notice = nil }
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: app.pages)
        .animation(.easeInOut(duration: 0.2), value: app.notice)
    }

    /// In a room but looking at a tab: one tap back to it, over the tab bar.
    @ViewBuilder private var backToRoom: some View {
        if let r = app.room, !app.pages.contains(where: { $0.isRoomPage }) {
            Button { app.openRoom(r.battle) } label: {
                HStack(spacing: 10) {
                    BarIcon(.battle, size: 20)
                    VStack(alignment: .leading, spacing: -2) {
                        Text("IN A ROOM").barText(10.5, .heading, Bar.gold)
                        Text(r.battle.title).barText(12.5, .medium).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Text("Back to room").barText(12.5, .medium)
                }
                .padding(.horizontal, 12)
                .frame(height: Bar.primaryTouch)
            }
            .buttonStyle(.bar(.link, focused: true))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func tabContent(_ t: LobbyTab) -> some View {
        @Bindable var app = app
        switch t {
        case .play: HomeScreen(model: app.home)
        case .rooms: RoomsScreen(model: app.home)
        case .friends: BarScreen(background: .lobby) { FriendsScreen(model: app.social) }
        case .chat: BarScreen(background: .lobby) { ChatScreen(model: app.social, selection: $app.chatSelection) }
        }
    }

    @ViewBuilder
    private func pageView(_ p: LobbyPage) -> some View {
        switch p {
        case .settings: SettingsScreen()
        case .skirmish: SkirmishScreen(model: app.skirmish, offline: false, onBack: { app.back() }, onOnline: {})
        case .room:
            if let r = app.room { RoomScreen(model: r).id(r.battle.id) } else { ShellPendingScreen(title: "Room", back: true) }
        case .maps, .options: EmptyView()
        }
    }
}

/// A screen that is not built yet: the theme's header and a line saying so.
struct ShellPendingScreen: View {
    @Environment(LobbyApp.self) private var app
    var title: String
    var back = false

    var body: some View {
        BarScreen(background: .lobby) {
            if back {
                BarHeader(title, leading: { BarHeaderButton("Back") { app.back() } })
            } else {
                BarHeader(title, sub: app.me.map { "Signed in as \($0.name)" }, trailing: {
                    Button { app.open(.settings) } label: {
                        BarIcon(.settings, size: 18).frame(width: 36, height: 30)
                    }
                    .buttonStyle(.bar(.simple))
                })
            }
            Spacer()
            Text("Not built yet").barText(13, .regular, Bar.grey)
            Spacer()
        }
    }
}
