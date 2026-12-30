// swift-tools-version: 6.2
import PackageDescription

let core: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let main: [SwiftSetting] = [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self)]

let package = Package(
    name: "Liltpad",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "Liltpad", targets: ["Liltpad"]),
        .executable(name: "liltpad-cli", targets: ["LiltpadCLI"]),
        .executable(name: "LiltpadPreview", targets: ["LiltpadPreview"]),
    ],
    dependencies: [
        .package(path: "Vendor/TinyASR"),
    ],
    targets: [
        // Plain value types and the contracts between the layers. Depends on nothing.
        .target(name: "LiltpadModel", swiftSettings: core),
        // The 167 KB cleanup model's engine, in C++. No dependencies outside Accelerate.
        .target(
            name: "LiltpadStudent",
            cxxSettings: [.unsafeFlags(["-std=c++20", "-O3"])],
            linkerSettings: [.linkedFramework("Accelerate")]
        ),
        // Audio, speech, text, storage and system integration. No UI.
        .target(
            name: "LiltpadCore",
            dependencies: [
                "LiltpadModel", "LiltpadStudent",
                .product(name: "TinyASRBridge", package: "TinyASR"),
            ],
            resources: [.process("Resources")],
            swiftSettings: core,
            linkerSettings: [.linkedLibrary("sqlite3"), .linkedLibrary("z")]
        ),
        // Every view. Knows only LiltpadModel, so it builds in seconds and runs on demo data.
        .target(name: "LiltpadUI", dependencies: ["LiltpadModel"], swiftSettings: main),
        .executableTarget(name: "LiltpadPreview", dependencies: ["LiltpadUI", "LiltpadModel"], swiftSettings: main),
        // The app: wires Core to UI.
        .executableTarget(
            name: "Liltpad",
            dependencies: ["LiltpadCore", "LiltpadUI", "LiltpadModel"],
            swiftSettings: main
        ),
        .executableTarget(name: "LiltpadCLI", dependencies: ["LiltpadCore", "LiltpadModel"], swiftSettings: core),
        .testTarget(name: "LiltpadTests", dependencies: ["Liltpad", "LiltpadUI", "LiltpadModel"], swiftSettings: main),
        .testTarget(name: "LiltpadCoreTests", dependencies: ["LiltpadCore", "LiltpadModel"], exclude: ["Fixtures"], swiftSettings: core),
    ],
    cxxLanguageStandard: .cxx20
)
