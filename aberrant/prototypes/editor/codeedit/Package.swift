// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CodeEditProbe",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(path: "../ProbeSupport"),
        .package(url: "https://github.com/CodeEditApp/CodeEditSourceEditor", exact: "0.15.2"),
        .package(url: "https://github.com/CodeEditApp/CodeEditLanguages", exact: "0.1.20"),
    ],
    targets: [.executableTarget(name: "CodeEditProbe", dependencies: [
        "ProbeSupport", "CodeEditSourceEditor", "CodeEditLanguages",
    ])]
)
