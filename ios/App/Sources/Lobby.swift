import BarLobby
import Foundation

/// What the lobby screens share: the game data from the content server and the lobby
/// service. LocalLobby until the backend exists (docs/lobby-client.md).
enum Lobby {
    /// https://<content host>/lobby/, next to the manifest.
    static let gameData = GameDataClient(
        base: Settings.contentURL.deletingLastPathComponent().appendingPathComponent("lobby", isDirectory: true),
        cacheDir: AppPaths.writeDir.appendingPathComponent("lobby-cache", isDirectory: true))

    static let service: LobbyService = {
        var o = LocalLobby.Options()
        o.launchHost = Settings.host
        o.launchPort = Settings.port
        return LocalLobby(options: o)
    }()
}

extension EngineLaunch {
    /// The started battle, as the engine joins it. The script password is not passed
    /// yet: our host takes none (docs/lobby-client.md).
    init(_ g: GameLaunch) {
        self.init(host: g.host, port: g.port, playerName: g.playerName)
    }
}
