// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ResonantKit",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ResonantCore", targets: ["ResonantCore", "ResonantUI", "ResonantEditor", "ResonantMarkdown"]),
        .executable(name: "resonant", targets: ["resonant"]),
        .executable(name: "resonant-gallery", targets: ["resonant-gallery"]),
    ],
    targets: [
        .target(name: "ResonantCore"),
        .target(name: "ResonantUI", dependencies: ["ResonantCore", "ResonantEditor", "ResonantMarkdown"], resources: [.process("Gallery/Resources")]),
        .target(name: "ResonantEditor", dependencies: ["ResonantCore"]),
        .target(name: "ResonantMarkdown", dependencies: ["ResonantCore"]),
        .executableTarget(name: "resonant", dependencies: ["ResonantCore"]),
        .executableTarget(name: "resonant-gallery", dependencies: ["ResonantCore", "ResonantUI"]),
        .testTarget(name: "ResonantCoreTests", dependencies: ["ResonantCore"]),
        .testTarget(name: "ResonantUITests", dependencies: ["ResonantUI"]),
        .testTarget(name: "ResonantEditorTests", dependencies: ["ResonantEditor"]),
        .testTarget(name: "ResonantMarkdownTests", dependencies: ["ResonantMarkdown"]),
        .testTarget(name: "resonantTests", dependencies: ["resonant"]),
        .testTarget(name: "ResonantGalleryTests", dependencies: ["resonant-gallery"]),
    ]
)
