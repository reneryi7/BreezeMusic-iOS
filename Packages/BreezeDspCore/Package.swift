// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "BreezeDspCore",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "BreezeDspCore",
            targets: ["BreezeDspCore"]
        )
    ],
    targets: [
        .target(
            name: "BreezeDspCore",
            path: "Sources/BreezeDspCore",
            publicHeadersPath: "include",
            cxxSettings: [
                .define("NDEBUG", .when(configuration: .release))
            ],
            linkerSettings: [
                .linkedLibrary("c++")
            ]
        ),
        .testTarget(
            name: "BreezeDspCoreTests",
            dependencies: ["BreezeDspCore"],
            path: "Tests/BreezeDspCoreTests"
        )
    ],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx17
)
