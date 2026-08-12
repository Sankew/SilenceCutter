// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "CutEngine",
    platforms: [
        // String form rather than .v26 so the manifest still parses on
        // toolchains whose PackageDescription predates the macOS 26 constant.
        .macOS("26.0")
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
