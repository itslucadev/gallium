// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Downloads",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Downloads", targets: ["Downloads"])],
    dependencies: [
        .package(path: "../Core")
    ],
    targets: [
        // For the Live targets that download models. Without an interface of its own: nothing else needs it.
        .target(name: "Downloads", dependencies: ["Core"], swiftSettings: [.treatAllWarnings(as: .error)]),
        .testTarget(name: "DownloadsTests", dependencies: ["Downloads"]),
    ]
)
