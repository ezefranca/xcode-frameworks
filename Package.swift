// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "xcode-frameworks",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "xcode-frameworks", targets: ["xcode-frameworks"]),
        .library(name: "XcodeFrameworksCore", targets: ["XcodeFrameworksCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        .package(url: "https://github.com/tuist/XcodeProj.git", from: "9.0.0"),
        .package(url: "https://github.com/kylef/PathKit.git", from: "1.0.1"),
    ],
    targets: [
        .target(
            name: "XcodeFrameworksCore",
            dependencies: [
                "PathKit",
                .product(name: "XcodeProj", package: "XcodeProj"),
            ]
        ),
        // A made-up project both test targets read.
        .target(
            name: "Fixtures",
            dependencies: [
                "PathKit",
                .product(name: "XcodeProj", package: "XcodeProj"),
            ],
            path: "Tests/Fixtures"
        ),
        .executableTarget(
            name: "xcode-frameworks",
            dependencies: [
                "XcodeFrameworksCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .testTarget(
            name: "XcodeFrameworksCoreTests",
            dependencies: ["XcodeFrameworksCore", "Fixtures"]
        ),
        .testTarget(
            name: "CommandTests",
            dependencies: ["xcode-frameworks", "Fixtures"]
        ),
    ]
)
