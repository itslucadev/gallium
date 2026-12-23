// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Hearing",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Hearing", targets: ["Hearing"]),
        .library(name: "HearingLive", targets: ["HearingLive"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        // Without the TTS and text-normalization traits: no unused voices, no prebuilt Rust library.
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.8", traits: ["Diarizer"]),
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(name: "Hearing", dependencies: ["Core"], swiftSettings: [.treatAllWarnings(as: .error)]),
        // Implementation. Only the app target depends on it.
        .target(
            name: "HearingLive",
            dependencies: ["Hearing", .product(name: "FluidAudio", package: "FluidAudio")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(name: "HearingTests", dependencies: ["Hearing", "HearingLive"]),
    ]
)
