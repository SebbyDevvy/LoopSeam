// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LoopSeam",
    platforms: [.macOS(.v13), .iOS(.v16), .visionOS(.v1)],
    products: [
        .library(name: "LoopSeam", targets: ["LoopSeam"]),
        .executable(name: "loopseam", targets: ["loopseam-cli"])
    ],
    targets: [
        .target(name: "LoopSeam"),
        .executableTarget(name: "loopseam-cli", dependencies: ["LoopSeam"]),
        .testTarget(name: "LoopSeamTests", dependencies: ["LoopSeam"])
    ]
)
