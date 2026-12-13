// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpokaneGolfCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "SpokaneGolfCore", targets: ["SpokaneGolfCore"]),
    ],
    targets: [
        .target(name: "SpokaneGolfCore"),
        .testTarget(name: "SpokaneGolfCoreTests", dependencies: ["SpokaneGolfCore"]),
    ]
)
