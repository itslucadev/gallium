// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Voice",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Voice", targets: ["Voice"]),
        .library(name: "VoiceLive", targets: ["VoiceLive"]),
    ],
    dependencies: [
        .package(path: "../Core")
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(name: "Voice", dependencies: ["Core"], swiftSettings: [.treatAllWarnings(as: .error)]),
        // Implementation. Only the app target depends on it.
        .target(
            name: "VoiceLive",
            dependencies: ["Voice"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(name: "VoiceTests", dependencies: ["Voice", "VoiceLive"]),
    ]
)
