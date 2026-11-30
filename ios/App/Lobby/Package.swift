// swift-tools-version:5.10
// The lobby's client layer: game data from the content server, and the backend-agnostic
// lobby service (rooms, players, teams, chat, friends, parties, invites, game start) with
// a local implementation. Foundation only, so `swift test` runs it on the Mac
// (docs/lobby-client.md).
import PackageDescription

let package = Package(
    name: "BarLobby",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "BarLobby", targets: ["BarLobby"]),
    ],
    targets: [
        .target(name: "BarLobby"),
        .testTarget(name: "BarLobbyTests", dependencies: ["BarLobby"], resources: [.copy("Fixtures")]),
    ]
)
