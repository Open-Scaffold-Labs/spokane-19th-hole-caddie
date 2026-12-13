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
        // Fixtures/ holds real-clip pose captures (JSON) that the tests read by file path, not as bundle resources.
        .testTarget(name: "SpokaneGolfCoreTests", dependencies: ["SpokaneGolfCore"], exclude: ["Fixtures"]),
    ]
)
