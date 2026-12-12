// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "BreezeDesignSystem",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "BreezeDesignSystem",
            targets: ["BreezeDesignSystem"]
        )
    ],
    dependencies: [
        .package(path: "../BreezeCore")
    ],
    targets: [
        .target(
            name: "BreezeDesignSystem",
            dependencies: [
                .product(name: "BreezeCore", package: "BreezeCore")
            ],
            path: "Sources/BreezeDesignSystem",
            resources: [
                .process("Shaders/BreezeShaders.metal")
            ]
        ),
        .testTarget(
            name: "BreezeDesignSystemTests",
            dependencies: [
                "BreezeDesignSystem",
                .product(name: "BreezeCore", package: "BreezeCore")
            ],
            path: "Tests/BreezeDesignSystemTests"
        )
    ]
)
