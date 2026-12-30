// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Hearing",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Hearing", targets: ["Hearing"]),
        .library(name: "HearingLive", targets: ["HearingLive"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Downloads"),
        .package(path: "../LocalRuntime"),
        // Without the TTS and text-normalization traits: no unused voices, no prebuilt Rust library.
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.8", traits: ["Diarizer"]),
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(
            name: "Hearing",
            dependencies: ["Core"],
            resources: [.process("Resources")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        // Implementation. Only the app target depends on it.
        .target(
            name: "HearingLive",
            dependencies: [
                "Hearing", "Downloads", "LocalRuntime", .product(name: "FluidAudio", package: "FluidAudio"),
            ],
            resources: [.process("Resources")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        // The live test: `swift run hearing-check`. Not part of the app.
        .executableTarget(
            name: "hearing-check",
            dependencies: ["Hearing", "HearingLive"],
            path: "Sources/HearingCheck",
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        // Compares the recognizers with each other: `docs/speed.md`. Not part of the app.
        .executableTarget(
            name: "recognizer-check",
            dependencies: ["Hearing", "HearingLive", "Downloads", "LocalRuntime"],
            path: "Sources/RecognizerCheck",
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(name: "HearingTests", dependencies: ["Hearing", "HearingLive", "Downloads"]),
    ]
)
