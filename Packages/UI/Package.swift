// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UI",
    defaultLocalization: "en",
    platforms: [.macOS(.v26)],
    products: [.library(name: "UI", targets: ["UI"])],
    dependencies: [
        .package(path: "../Core"),
        .package(path: "../Session"),
        .package(path: "../Store"),
        .package(url: "https://github.com/jaywcjlove/PermissionFlow", exact: "3.1.0"),
    ],
    targets: [
        .target(
            name: "UI",
            dependencies: ["Core", "Session", "Store", .product(name: "PermissionFlow", package: "PermissionFlow")],
            resources: [.process("Resources")],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(name: "UITests", dependencies: ["UI"]),
    ]
)
