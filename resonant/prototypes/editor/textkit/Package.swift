// swift-tools-version: 5.9
import PackageDescription

enum Grammar: CaseIterable {
    case swift, zig, typescript, javascript, json, markdown, yaml, bash, python, go, rust

    var source: (String, String, String) {
        switch self {
        case .swift: ("alex-pinkus/tree-sitter-swift", "82bb3a533e0801fd2bbaa11dc49676e10bf41948", "TreeSitterSwift")
        case .zig: ("tree-sitter-grammars/tree-sitter-zig", "1.1.2", "TreeSitterZig")
        case .typescript: ("tree-sitter/tree-sitter-typescript", "0.23.2", "TreeSitterTypeScript")
        case .javascript: ("tree-sitter/tree-sitter-javascript", "0.23.1", "TreeSitterJavaScript")
        case .json: ("tree-sitter/tree-sitter-json", "0.24.8", "TreeSitterJSON")
        case .markdown: ("tree-sitter-grammars/tree-sitter-markdown", "0.5.4", "TreeSitterMarkdown")
        case .yaml: ("tree-sitter-grammars/tree-sitter-yaml", "0.7.0", "TreeSitterYAML")
        case .bash: ("tree-sitter/tree-sitter-bash", "0.25.1", "TreeSitterBash")
        case .python: ("tree-sitter/tree-sitter-python", "0.23.6", "TreeSitterPython")
        case .go: ("tree-sitter/tree-sitter-go", "0.25.0", "TreeSitterGo")
        case .rust: ("tree-sitter/tree-sitter-rust", "0.24.2", "TreeSitterRust")
        }
    }

    var identity: String { String(source.0.split(separator: "/")[1]) }
    var package: Package.Dependency {
        let url = "https://github.com/\(source.0)"
        return self == .swift ? .package(url: url, revision: source.1) : .package(url: url, exact: .init(stringLiteral: source.1))
    }
    var product: Target.Dependency { .product(name: source.2, package: identity) }
}

let package = Package(
    name: "TextKitProbe",
    platforms: [.macOS("15.0")],
    dependencies: [
        .package(path: "../ProbeSupport"),
        .package(url: "https://github.com/tree-sitter/swift-tree-sitter", exact: "0.10.0"),
    ] + Grammar.allCases.map(\.package),
    targets: [
        .executableTarget(name: "TextKitProbe", dependencies: [
            "ProbeSupport", .product(name: "SwiftTreeSitter", package: "swift-tree-sitter"),
        ] + Grammar.allCases.map(\.product)),
    ]
)
