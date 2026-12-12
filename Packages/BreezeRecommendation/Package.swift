// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "BreezeRecommendation",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "BreezeRecommendation",
            targets: ["BreezeRecommendation"]
        )
    ],
    dependencies: [
        .package(path: "../BreezeCore"),
        .package(path: "../BreezeKugouKit")
    ],
    targets: [
        .target(
            name: "BreezeRecommendation",
            dependencies: [
                .product(name: "BreezeCore", package: "BreezeCore"),
                .product(name: "BreezeKugouKit", package: "BreezeKugouKit")
            ],
            path: "Sources/BreezeRecommendation"
        ),
        .testTarget(
            name: "BreezeRecommendationTests",
            dependencies: [
                "BreezeRecommendation",
                .product(name: "BreezeCore", package: "BreezeCore")
            ],
            path: "Tests/BreezeRecommendationTests"
        )
    ]
)
