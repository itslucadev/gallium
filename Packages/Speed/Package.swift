// swift-tools-version: 6.2
import PackageDescription

/// Measures how long Gallium takes from the last spoken word. Not part of the app: see docs/speed.md.
let package = Package(
    name: "Speed",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Decider"),
        .package(path: "../Downloads"),
        .package(path: "../Hearing"),
        .package(path: "../LocalModel"),
        .package(path: "../Models"),
        .package(path: "../Pilot"),
        .package(path: "../Session"),
        .package(path: "../Store"),
        .package(path: "../Voice"),
    ],
    targets: [
        .executableTarget(
            name: "gallium-speed",
            dependencies: [
                "Core", "Downloads", "Store",
                .product(name: "Decider", package: "Decider"), .product(name: "DeciderLive", package: "Decider"),
                .product(name: "Hearing", package: "Hearing"), .product(name: "HearingLive", package: "Hearing"),
                .product(name: "LocalModel", package: "LocalModel"),
                .product(name: "LocalModelLive", package: "LocalModel"),
                .product(name: "Models", package: "Models"), .product(name: "ModelsLive", package: "Models"),
                .product(name: "Pilot", package: "Pilot"), .product(name: "PilotLive", package: "Pilot"),
                .product(name: "Session", package: "Session"), .product(name: "SessionLive", package: "Session"),
                .product(name: "Voice", package: "Voice"), .product(name: "VoiceLive", package: "Voice"),
            ],
            path: "Sources/GalliumSpeed"
        )
    ]
)
