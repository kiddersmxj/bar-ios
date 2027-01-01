import BarLobby
import SwiftUI

/// Settings, from the gear on Home (docs/lobby-design.md, Settings). Holds what exists
/// today: graphics tier, the server (BAR's official lobby or ours), how touch reaches
/// BAR's rooms, name or BAR account,
/// the account as the server sees it, build and content, and the hidden direct join.
struct SettingsScreen: View {
    @Environment(LobbyApp.self) private var app
    @State private var quality = Quality.choice.map { $0.rawValue } ?? "auto"
    @State private var name = Settings.playerName
    @State private var contentSize = ""
    @State private var renaming = false
    @State private var server = Settings.lobbyServer
    @State private var touch = Settings.barRoomTouch

    var body: some View {
        BarScreen(background: .room) {
            BarHeader("Settings", sub: "This phone", leading: { BarHeaderButton("Back") { app.back() } })
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    BarHeading("Graphics").padding(.top, 14)
                    VStack(alignment: .leading, spacing: 8) {
                        let auto = Quality.autoTier()
                        BarSegment(selection: $quality,
                                   items: [("auto", "Auto (\(auto.title))", 0)] + QualityTier.allCases.map { ($0.rawValue, $0.title, 0) },
                                   scrolls: false)
                        Text("Auto is this phone's tier. A lower one runs big games faster.")
                            .barText(10.5, .regular, Bar.grey)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).barPanel()

                    // A choice only when the build has a lobby of its own (local.conf).
                    if Settings.ownLobby {
                        BarHeading("Server").padding(.top, 10)
                        VStack(alignment: .leading, spacing: 8) {
                            BarSegment(selection: $server,
                                       items: [(LobbyServerMode.official, LobbyServerMode.official.serverName, 0),
                                               (LobbyServerMode.own, LobbyServerMode.own.serverName, 0)],
                                       scrolls: false)
                            Text(server == .official ? "Everyone, PC and phone, with a BAR account." : "Friends on your own server, no password.")
                                .barText(10.5, .regular, Bar.grey)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).barPanel()
                    }

                    if server == .official {
                        // Interim switch until the user widget path is tried on a phone
                        // (mobile-game.md, Touch in BAR rooms).
                        BarHeading("Touch in BAR rooms").padding(.top, 10)
                        VStack(alignment: .leading, spacing: 8) {
                            BarSegment(selection: $touch,
                                       items: [(TouchPath.overlay, "Touch overlay", 0),
                                               (TouchPath.userWidgets, "User widgets", 0)],
                                       scrolls: false)
                            Text(touch == .overlay ? "Touch controls load as part of the game, as on an own server."
                                 : "Touch controls load as your own widgets, as BAR allows; no overlay.")
                                .barText(10.5, .regular, Bar.grey)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).barPanel()
                    }

                    BarHeading("Account").padding(.top, 10)
                    if Settings.lobbyServer == .official {
                        barAccount
                    } else {
                        ownServerAccount
                    }

                    BarHeading("About").padding(.top, 10)
                    VStack(alignment: .leading, spacing: 10) {
                        row("App build", AppInfo.buildStamp)
                        row("Game", GameInfo.load().game)
                        row("Engine", GameInfo.load().engine)
                        row("Content on the phone", contentSize)
                    }
                    .padding(12).barPanel()

                    BarHeading("Debug").padding(.top, 10)
                    BarButton("Direct join (host and port)", kind: .simple, size: 12.5, height: 40) {
                        app.host?.showDebugJoin()
                    }
                    Spacer().frame(height: 20)
                }
            }
            .scrollIndicators(.hidden)
        }
        .onChange(of: quality) { _, v in Quality.choice = QualityTier(rawValue: v) }
        .onChange(of: touch) { _, v in Settings.barRoomTouch = v }
        .onChange(of: server) { _, v in if v != Settings.lobbyServer { app.switchServer(to: v) } }
        .task { contentSize = await Task.detached { SettingsScreen.size(AppPaths.contentDir) }.value }
    }

    /// An own lobby: the display name, renamed on the lobby, and the login it knows us by.
    private var ownServerAccount: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Display name").barText(11, .regular, Bar.grey)
            HStack(spacing: 8) {
                BarEditBox("Name", text: $name) { saveName() }
                BarButton(renaming ? "..." : "Rename", kind: .link, size: 12, height: 34) { saveName() }
                    .frame(width: 82).disabled(renaming)
            }
            Text("Your one name on this server, on phones and PCs. Renaming frees the old one.")
                .barText(10.5, .regular, Bar.grey)
            BarLine()
            row("Login", app.me?.login.map { $0 + (app.me?.device.map { " on \($0)" } ?? "") } ?? "")
            row("Server", Settings.lobbyHost)
        }
        .padding(12).barPanel()
    }

    /// BAR's lobby: the account is BAR's; name and password changes are on its website.
    private var barAccount: some View {
        VStack(alignment: .leading, spacing: 10) {
            row("BAR account", app.me?.name ?? BarAccount.name ?? "")
            row("Kept in", "this phone's Keychain")
            Text("Rename or change the password on BAR's website.").barText(10.5, .regular, Bar.grey)
            BarButton("Sign out", kind: .simple, size: 12.5, height: 40) {
                BarAccount.forgetPassword()
                app.switchServer(to: .official)
            }
        }
        .padding(12).barPanel()
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).barText(12, .regular, Bar.grey)
            Spacer(minLength: 10)
            Text(v).barText(12, .regular).lineLimit(2).multilineTextAlignment(.trailing)
        }
    }

    /// Renames the account on the lobby: the login keeps one name, and the old
    /// one is free for anyone afterwards.
    private func saveName() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard LocalLobby.validName(n) else {
            app.say("Name: " + LocalLobby.nameRule)
            return
        }
        guard n != app.me?.name else { return }
        renaming = true
        Task {
            defer { renaming = false }
            do {
                let u = try await app.service.rename(to: n)
                Settings.playerName = u.name
                app.me = u
                app.say("You are \(u.name) now")
            } catch {
                name = app.me?.name ?? Settings.playerName
                app.show(error)
            }
        }
    }

    nonisolated static func size(_ dir: URL) -> String {
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let u as URL in e { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }
        return LaunchFlow.size(total)
    }
}
