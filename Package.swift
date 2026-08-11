// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "CutEngine",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(name: "CutEngine", targets: ["CutEngine"]),
        .executable(name: "cutcli", targets: ["cutcli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "CutEngine",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit"),
            ],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
        .executableTarget(
            name: "cutcli",
            dependencies: ["CutEngine"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
        .executableTarget(
            name: "SilenceCutterApp",
            dependencies: ["CutEngine"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
            linkerSettings: [
                .linkedFramework("AVKit"),
            ],
        ),
        .testTarget(
            name: "CutEngineTests",
            dependencies: ["CutEngine"],
            resources: [.copy("Fixtures")],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ],
        ),
    ]
)
