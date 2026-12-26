// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Session",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Session", targets: ["Session"]),
        .library(name: "SessionLive", targets: ["SessionLive"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Decider"),
        .package(path: "../Hearing"),
        .package(path: "../Models"),
        .package(path: "../Pilot"),
        .package(path: "../Store"),
        .package(path: "../Voice"),
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(name: "Session", dependencies: ["Core"], swiftSettings: [.treatAllWarnings(as: .error)]),
        // Implementation. Only the app target depends on it.
        .target(
            name: "SessionLive",
            dependencies: ["Session", "Decider", "Hearing", "Models", "Pilot", "Store", "Voice"],
            resources: [.process("Resources")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "SessionTests",
            dependencies: ["Session", "SessionLive", "Decider", "Hearing", "Models", "Pilot", "Store", "Voice"]),
    ]
)
