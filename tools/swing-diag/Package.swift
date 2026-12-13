// swift-tools-version: 6.0
import PackageDescription

// Developer tool, macOS only. Not part of the app or the SpokaneGolfCore package. It reads swing clips with
// AVFoundation + Vision the same way the app's OnDeviceSwingPoseExtractor does and prints what the analyzer says, so a
// change to the Swing Coach math can be checked against real clips on a Mac. Nothing here touches the network.
let package = Package(
    name: "swing-diag",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../Packages/SpokaneGolfCore")],
    targets: [
        .executableTarget(
            name: "swing-diag",
            dependencies: [.product(name: "SpokaneGolfCore", package: "SpokaneGolfCore")]
        ),
    ],
    swiftLanguageModes: [.v5]
)
