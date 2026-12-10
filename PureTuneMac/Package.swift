// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PureTuneMac",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PureTuneCore", targets: ["PureTuneCore"]),
        .executable(name: "PureTune", targets: ["PureTune"])
    ],
    targets: [
        .target(
            name: "PureTuneCore",
            path: "Sources/PureTuneCore"
        ),
        .executableTarget(
            name: "PureTune",
            dependencies: ["PureTuneCore"],
            path: "Sources/PureTuneApp",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "PureTuneCoreTests",
            dependencies: ["PureTuneCore"],
            path: "Tests/PureTuneCoreTests"
        )
    ]
)
