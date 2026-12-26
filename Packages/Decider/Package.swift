// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Decider",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Decider", targets: ["Decider"]),
        .library(name: "DeciderLive", targets: ["DeciderLive"]),
    ],
    dependencies: [
        .package(path: "../Core")
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(name: "Decider", dependencies: ["Core"], swiftSettings: [.treatAllWarnings(as: .error)]),
        // Implementation. Only the app target depends on it.
        .target(
            name: "DeciderLive",
            dependencies: ["Decider"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(name: "DeciderTests", dependencies: ["Decider", "DeciderLive"]),
    ]
)
