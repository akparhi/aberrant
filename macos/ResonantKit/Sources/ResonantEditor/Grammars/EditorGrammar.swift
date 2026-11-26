import Foundation
import SwiftTreeSitter
import TreeSitterBash
import TreeSitterGo
import TreeSitterJSON
import TreeSitterJavaScript
import TreeSitterMarkdown
import TreeSitterPython
import TreeSitterRust
import TreeSitterSwift
import TreeSitterTSX
import TreeSitterTypeScript
import TreeSitterYAML
import TreeSitterZig

struct EditorGrammar {
    let language: Language
    private let queryBundles: [String]

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "swift": self.init(tree_sitter_swift(), "Swift")
        case "zig": self.init(tree_sitter_zig(), "Zig")
        case "ts", "mts", "cts": self.init(tree_sitter_typescript(), "TypeScript", inheritsJavaScript: true)
        case "tsx": self.init(tree_sitter_tsx(), "TypeScript", target: "TSX", inheritsJavaScript: true)
        case "js", "jsx", "mjs", "cjs": self.init(tree_sitter_javascript(), "JavaScript")
        case "json": self.init(tree_sitter_json(), "JSON")
        case "md", "markdown": self.init(tree_sitter_markdown(), "Markdown")
        case "yaml", "yml": self.init(tree_sitter_yaml(), "YAML")
        case "sh", "bash": self.init(tree_sitter_bash(), "Bash")
        case "py": self.init(tree_sitter_python(), "Python")
        case "go": self.init(tree_sitter_go(), "Go")
        case "rs": self.init(tree_sitter_rust(), "Rust")
        default: return nil
        }
    }

    private init(_ pointer: OpaquePointer, _ package: String, target: String? = nil, inheritsJavaScript: Bool = false) {
        language = Language(pointer)
        let bundleName = "TreeSitter\(package)_TreeSitter\(target ?? package).bundle"
        queryBundles = inheritsJavaScript ? ["TreeSitterJavaScript_TreeSitterJavaScript.bundle", bundleName] : [bundleName]
    }

    func highlightsQuery() -> Query? {
        var data = Data()
        for name in queryBundles {
            guard let url = Self.highlightsURL(bundleName: name), let query = try? Data(contentsOf: url) else { return nil }
            data.append(query)
            data.append(0x0A)
        }
        return try? Query(language: language, data: data)
    }

    private static func highlightsURL(bundleName: String) -> URL? {
        let hostingBundle = Bundle(for: Highlighter.self)
        // SwiftPM puts grammar bundles beside its executables and test bundles; Xcode embeds them in app resources.
        let directories = [Bundle.main.resourceURL, hostingBundle.resourceURL,
                           hostingBundle.bundleURL.deletingLastPathComponent()]
        for directory in directories.compactMap({ $0 }) {
            let bundle = Bundle(url: directory.appendingPathComponent(bundleName))
            if let url = bundle?.url(forResource: "highlights", withExtension: "scm", subdirectory: "queries") {
                return url
            }
        }
        return nil
    }
}
