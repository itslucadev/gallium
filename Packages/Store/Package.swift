// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Store",
    platforms: [.macOS(.v26)],
    products: [.library(name: "Store", targets: ["Store"])],
    dependencies: [.package(path: "../Core")],
    targets: [
        .target(name: "Store", dependencies: ["Core"], swiftSettings: [.treatAllWarnings(as: .error)]),
        .testTarget(name: "StoreTests", dependencies: ["Store"]),
    ]
)
