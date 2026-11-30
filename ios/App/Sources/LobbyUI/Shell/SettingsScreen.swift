import BarLobby
import SwiftUI

/// Settings, from the gear on Home (docs/lobby-design.md, Settings). Holds what exists
/// today: graphics tier, name, the account as the server sees it, build and content, and
/// the hidden direct join.
struct SettingsScreen: View {
    @Environment(LobbyApp.self) private var app
    @State private var quality = Quality.choice.map { $0.rawValue } ?? "auto"
    @State private var name = Settings.playerName
    @State private var contentSize = ""
    @State private var renaming = false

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

                    BarHeading("Account").padding(.top, 10)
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
                        row("Tailscale", app.me?.login.map { $0 + (app.me?.device.map { " on \($0)" } ?? "") } ?? "on the tailnet")
                        row("Server", Settings.contentURL.host ?? "")
                    }
                    .padding(12).barPanel()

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
        .task { contentSize = await Task.detached { SettingsScreen.size(AppPaths.contentDir) }.value }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).barText(12, .regular, Bar.grey)
            Spacer(minLength: 10)
            Text(v).barText(12, .regular).lineLimit(2).multilineTextAlignment(.trailing)
        }
    }

    /// Renames the account on the lobby: the Tailscale login keeps one name, and the old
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
