// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "BreezeCore",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "BreezeCore",
            targets: ["BreezeCore"]
        )
    ],
    targets: [
        .target(
            name: "BreezeCore",
            path: "Sources/BreezeCore"
        ),
        .testTarget(
            name: "BreezeCoreTests",
            dependencies: ["BreezeCore"],
            path: "Tests/BreezeCoreTests"
        )
    ]
)
