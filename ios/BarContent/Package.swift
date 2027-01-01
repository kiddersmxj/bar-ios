// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "BarContent",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "BarContent", targets: ["BarContent"]),
        .executable(name: "bar-content-sync", targets: ["bar-content-sync"]),
        .executable(name: "bar-official-fetch", targets: ["bar-official-fetch"]),
        .executable(name: "bar-astc", targets: ["bar-astc"]),
    ],
    targets: [
        // ddsastc (content/astc, linked in) with astcenc, bcdec and the LZMA SDK's 7z
        // decoder, vendored under Sources/CAstc/vendor with their licences. arm64 only.
        .target(
            name: "CAstc",
            exclude: ["vendor/astcenc/LICENSE.txt", "vendor/bcdec/LICENSE"],
            cSettings: [.headerSearchPath("vendor/lzma")],
            cxxSettings: [
                .headerSearchPath("vendor/astcenc"),
                .headerSearchPath("vendor/bcdec"),
                .define("DDSASTC_NO_MAIN"),
                .define("ASTCENC_NEON", to: "1"),
                .define("ASTCENC_SVE", to: "0"),
                .define("ASTCENC_SSE", to: "0"),
                .define("ASTCENC_AVX", to: "0"),
                .define("ASTCENC_POPCNT", to: "0"),
                .define("ASTCENC_F16C", to: "0"),
                // astcenc's invariance build, as its CMake sets it, so the phone's
                // blocks match the ones made on an x86 server.
                .unsafeFlags(["-ffp-contract=off", "-O3"]),
            ]
        ),
        .target(name: "BarContent", dependencies: ["CAstc"]),
        .executableTarget(name: "bar-content-sync", dependencies: ["BarContent"]),
        .executableTarget(name: "bar-official-fetch", dependencies: ["BarContent"]),
        .executableTarget(name: "bar-astc", dependencies: ["BarContent"]),
        .testTarget(name: "BarContentTests", dependencies: ["BarContent"]),
    ],
    cxxLanguageStandard: .cxx17
)
