// swift-tools-version: 6.2
import PackageDescription

let core: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let main: [SwiftSetting] = [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]

let package = Package(
    name: "Talkspun",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "Talkspun", targets: ["Talkspun"]),
        .executable(name: "talkspun-cli", targets: ["TalkspunCLI"]),
        .executable(name: "TalkspunPreview", targets: ["TalkspunPreview"]),
    ],
    dependencies: [
        .package(path: "Vendor/TinyASR"),
    ],
    targets: [
        // Plain value types and the contracts between the layers. Depends on nothing.
        .target(name: "TalkspunModel", swiftSettings: core),
        // The 167 KB cleanup model's engine, in C++. No dependencies outside Accelerate.
        .target(
            name: "TalkspunStudent",
            cxxSettings: [.unsafeFlags(["-std=c++20", "-O3"])],
            linkerSettings: [.linkedFramework("Accelerate")]
        ),
        // Audio, speech, text, storage and system integration. No UI.
        .target(
            name: "TalkspunCore",
            dependencies: [
                "TalkspunModel", "TalkspunStudent",
                .product(name: "TinyASRBridge", package: "TinyASR"),
            ],
            resources: [.process("Resources")],
            swiftSettings: core,
            linkerSettings: [.linkedLibrary("sqlite3"), .linkedLibrary("z")]
        ),
        // Every view. Knows only TalkspunModel, so it builds in seconds and runs on demo data.
        .target(name: "TalkspunUI", dependencies: ["TalkspunModel"], swiftSettings: main),
        .executableTarget(name: "TalkspunPreview", dependencies: ["TalkspunUI", "TalkspunModel"], swiftSettings: main),
        // The app: wires Core to UI.
        .executableTarget(
            name: "Talkspun",
            dependencies: ["TalkspunCore", "TalkspunUI", "TalkspunModel"],
            swiftSettings: main
        ),
        .executableTarget(name: "TalkspunCLI", dependencies: ["TalkspunCore", "TalkspunModel"], swiftSettings: core),
        .testTarget(name: "TalkspunTests", dependencies: ["Talkspun", "TalkspunUI", "TalkspunModel"], swiftSettings: main),
        .testTarget(name: "TalkspunCoreTests", dependencies: ["TalkspunCore", "TalkspunModel"], exclude: ["Fixtures"], swiftSettings: core),
    ],
    cxxLanguageStandard: .cxx20
)
