// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "BreezeKugouKit",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "BreezeKugouKit",
            targets: ["BreezeKugouKit"]
        )
    ],
    dependencies: [
        .package(path: "../BreezeCore")
    ],
    targets: [
        .target(
            name: "CBreezeZlib",
            path: "Sources/CBreezeZlib",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "BreezeKugouKit",
            dependencies: [
                "CBreezeZlib",
                .product(name: "BreezeCore", package: "BreezeCore")
            ],
            path: "Sources/BreezeKugouKit",
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .testTarget(
            name: "BreezeKugouKitTests",
            dependencies: [
                "BreezeKugouKit",
                .product(name: "BreezeCore", package: "BreezeCore")
            ],
            path: "Tests/BreezeKugouKitTests"
        )
    ]
)
