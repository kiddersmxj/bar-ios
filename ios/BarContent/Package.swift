// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "BarContent",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "BarContent", targets: ["BarContent"]),
        .executable(name: "bar-content-sync", targets: ["bar-content-sync"]),
    ],
    targets: [
        .target(name: "BarContent"),
        .executableTarget(name: "bar-content-sync", dependencies: ["BarContent"]),
        .testTarget(name: "BarContentTests", dependencies: ["BarContent"]),
    ]
)
