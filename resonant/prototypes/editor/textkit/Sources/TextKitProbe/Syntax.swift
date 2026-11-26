import AppKit
import ProbeSupport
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

@MainActor final class Syntax {
    private let parser = Parser()
    private let query: Query
    private(set) var captureCount = 0

    init?(url: URL) throws {
        let grammar: (OpaquePointer, String, String)
        switch url.pathExtension.lowercased() {
        case "swift": grammar = (tree_sitter_swift(), "Swift", "Swift")
        case "zig": grammar = (tree_sitter_zig(), "Zig", "Zig")
        case "ts": grammar = (tree_sitter_typescript(), "TypeScript", "TypeScript")
        case "tsx": grammar = (tree_sitter_tsx(), "TypeScript", "TSX")
        case "js", "jsx", "mjs", "cjs": grammar = (tree_sitter_javascript(), "JavaScript", "JavaScript")
        case "json": grammar = (tree_sitter_json(), "JSON", "JSON")
        case "md", "markdown": grammar = (tree_sitter_markdown(), "Markdown", "Markdown")
        case "yaml", "yml": grammar = (tree_sitter_yaml(), "YAML", "YAML")
        case "sh", "bash": grammar = (tree_sitter_bash(), "Bash", "Bash")
        case "py": grammar = (tree_sitter_python(), "Python", "Python")
        case "go": grammar = (tree_sitter_go(), "Go", "Go")
        case "rs": grammar = (tree_sitter_rust(), "Rust", "Rust")
        default: return nil
        }
        let language = Language(grammar.0)
        try parser.setLanguage(language)
        let folder = Bundle.main.executableURL!.deletingLastPathComponent()
        let queryURL = folder.appendingPathComponent("TreeSitter\(grammar.1)_TreeSitter\(grammar.2).bundle/Contents/Resources/queries/highlights.scm")
        query = try Query(language: language, url: queryURL)
    }

    func apply(to storage: NSTextStorage, palette: SyntaxTheme) {
        let source = storage.string
        captureCount = 0
        guard let tree = parser.parse(source), storage.length > 0 else { return }
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.addAttribute(.foregroundColor, value: palette.text,
                             range: NSRange(location: 0, length: storage.length))
        for capture in query.execute(in: tree).resolve(with: .init(string: source)).highlights() {
            let color: NSColor
            if capture.name == "text.title" {
                storage.addAttribute(.foregroundColor, value: palette.keyword, range: capture.range)
                captureCount += 1
                continue
            }

            switch capture.name.split(separator: ".").first {
            case "keyword", "operator": color = palette.keyword
            case "string", "character": color = palette.string
            case "number", "float", "constant": color = palette.number
            case "comment": color = palette.comment
            default: continue
            }
            storage.addAttribute(.foregroundColor, value: color, range: capture.range)
            captureCount += 1
        }
    }
}
