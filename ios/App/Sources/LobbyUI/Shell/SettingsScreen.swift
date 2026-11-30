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
                            BarButton("Save", kind: .link, size: 12, height: 34) { saveName() }.frame(width: 72)
                        }
                        Text("Used from the next sign in. PC players see this name.").barText(10.5, .regular, Bar.grey)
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

    private func saveName() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n.count <= 32,
              n.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-[]".contains($0)) }) else {
            app.say("Name: letters, digits, _ - [ ], up to 32")
            return
        }
        Settings.playerName = n
        app.say("Saved. Used from the next sign in.")
    }

    nonisolated static func size(_ dir: URL) -> String {
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let u as URL in e { total += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        }
        return LaunchFlow.size(total)
    }
}
