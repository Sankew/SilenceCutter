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
    targets: [
        .target(
            name: "CutEngine",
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
