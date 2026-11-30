import BarLobby
import Foundation

/// What the lobby screens share: the game data from the content server and the lobby
/// service: our lobby over the tailnet (SpringLobby), or with `-BarLocalLobby YES` the
/// in-memory one with made-up players (docs/lobby-client.md).
enum Lobby {
    /// https://<content host>/lobby/, next to the manifest.
    static let gameData = GameDataClient(
        base: Settings.contentURL.deletingLastPathComponent().appendingPathComponent("lobby", isDirectory: true),
        cacheDir: AppPaths.writeDir.appendingPathComponent("lobby-cache", isDirectory: true))

    static let service: LobbyService = {
        if Settings.useLocalLobby {
            var o = LocalLobby.Options()
            o.launchHost = Settings.host
            o.launchPort = Settings.port
            return LocalLobby(options: o)
        }
        var o = SpringLobby.Options()
        o.host = Settings.lobbyHost
        o.port = Settings.lobbyPort
        o.agent = "BAR-iOS \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")"
        return SpringLobby(options: o)
    }()
}

extension EngineLaunch {
    /// The started battle, as the engine joins it, with the lobby's script password.
    init(_ g: GameLaunch) {
        self.init(host: g.host, port: g.port, playerName: g.playerName, scriptPassword: g.scriptPassword)
    }
}
