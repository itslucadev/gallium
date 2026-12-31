// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalRuntime",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LocalRuntime", targets: ["LocalRuntime"]),
        .library(name: "LocalRuntimeStub", targets: ["LocalRuntimeStub"]),
    ],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Downloads"),
    ],
    targets: [
        // For the Live targets whose models run in llama.cpp. Without an interface of its own: nothing else needs it.
        .target(
            name: "LocalRuntime", dependencies: ["Core", "Downloads"],
            swiftSettings: [.treatAllWarnings(as: .error)]),
        // Stands in for the program, only for tests of the packages that use it.
        .target(
            name: "LocalRuntimeStub", dependencies: ["LocalRuntime"], swiftSettings: [.treatAllWarnings(as: .error)]),
        .testTarget(name: "LocalRuntimeTests", dependencies: ["LocalRuntime", "LocalRuntimeStub", "Downloads"]),
    ]
)
