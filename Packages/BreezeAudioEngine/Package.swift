// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "BreezeAudioEngine",
    platforms: [
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "BreezeAudioEngine",
            targets: ["BreezeAudioUnitObjC", "BreezeAudioEngine"]
        )
    ],
    dependencies: [
        .package(path: "../BreezeCore"),
        .package(path: "../BreezeDspCore"),
        .package(url: "https://github.com/sbooth/SFBAudioEngine.git", from: "0.15.0")
    ],
    targets: [
        .target(
            name: "BreezeAudioUnitObjC",
            dependencies: [
                .product(name: "BreezeDspCore", package: "BreezeDspCore")
            ],
            path: "Sources/BreezeAudioUnitObjC",
            publicHeadersPath: "include",
            cxxSettings: [
                .define("NDEBUG", .when(configuration: .release))
            ],
            linkerSettings: [
                .linkedFramework("AudioToolbox"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Accelerate"),
                .linkedLibrary("c++")
            ]
        ),
        .target(
            name: "BreezeAudioEngine",
            dependencies: [
                "BreezeAudioUnitObjC",
                .product(name: "BreezeCore", package: "BreezeCore"),
                .product(name: "BreezeDspCore", package: "BreezeDspCore"),
                .product(name: "SFBAudioEngine", package: "SFBAudioEngine")
            ],
            path: "Sources/BreezeAudioEngine",
            linkerSettings: [
                .linkedFramework("AVFoundation"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("MediaPlayer"),
                .linkedFramework("ImageIO"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "BreezeAudioEngineTests",
            dependencies: [
                "BreezeAudioEngine",
                .product(name: "BreezeCore", package: "BreezeCore"),
                .product(name: "BreezeDspCore", package: "BreezeDspCore")
            ],
            path: "Tests/BreezeAudioEngineTests"
        )
    ],
    cLanguageStandard: .c11,
    cxxLanguageStandard: .cxx20
)
