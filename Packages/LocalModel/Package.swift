// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalModel",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LocalModel", targets: ["LocalModel"]),
        .library(name: "LocalModelLive", targets: ["LocalModelLive"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Downloads"),
        .package(path: "../LocalRuntime"),
    ],
    targets: [
        // Interface, value types and fake. Other modules depend on this target only.
        .target(name: "LocalModel", dependencies: ["Core"], swiftSettings: [.treatAllWarnings(as: .error)]),
        // Implementation. Only the app target depends on it.
        .target(
            name: "LocalModelLive",
            dependencies: ["LocalModel", "Downloads", "LocalRuntime"],
            resources: [.process("Resources")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "LocalModelTests",
            dependencies: [
                "LocalModel", "LocalModelLive", "Downloads", "LocalRuntime",
                .product(name: "LocalRuntimeStub", package: "LocalRuntime"),
            ]),
    ]
)
