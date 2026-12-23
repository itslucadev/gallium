// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Models",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Models", targets: ["Models"]),
        .library(name: "ModelsLive", targets: ["ModelsLive"]),
    ],
    dependencies: [
        .package(path: "../Core")
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(
            name: "Models",
            dependencies: ["Core"],
            resources: [.process("Resources")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        // Implementation. Only the app target depends on it.
        .target(
            name: "ModelsLive",
            dependencies: ["Models"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(name: "ModelsTests", dependencies: ["Models", "ModelsLive"]),
    ]
)
