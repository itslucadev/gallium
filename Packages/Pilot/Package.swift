// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Pilot",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Pilot", targets: ["Pilot"]),
        .library(name: "PilotLive", targets: ["PilotLive"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Decider"),
        .package(path: "../Models"),
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(name: "Pilot", dependencies: ["Core", "Models"], swiftSettings: [.treatAllWarnings(as: .error)]),
        // Implementation. Only the app target depends on it.
        .target(
            name: "PilotLive",
            dependencies: ["Pilot", "Decider"],
            resources: [.process("Resources")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(name: "PilotTests", dependencies: ["Decider", "Pilot", "PilotLive"]),
    ]
)
