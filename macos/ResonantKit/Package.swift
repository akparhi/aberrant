// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ResonantKit",
    platforms: [.macOS(.v13)],
    products: [.library(name: "ResonantCore", targets: ["ResonantCore"])],
    targets: [
        .target(name: "ResonantCore"),
        .testTarget(name: "ResonantCoreTests", dependencies: ["ResonantCore"]),
    ]
)
