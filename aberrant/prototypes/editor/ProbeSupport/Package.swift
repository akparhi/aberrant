// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ProbeSupport",
    platforms: [.macOS("15.0")],
    products: [.library(name: "ProbeSupport", targets: ["ProbeSupport"])],
    targets: [.target(name: "ProbeSupport"), .executableTarget(name: "EmptyProbe", dependencies: ["ProbeSupport"])]
)
