import AppKit
import ResonantCore
import SwiftTreeSitter

/// Create one highlighter per live document and release it when the editor closes.
@MainActor
public final class Highlighter {
    private let parser: Parser
    private let query: Query

    public init?(fileExtension: String) {
        guard let grammar = EditorGrammar(fileExtension: fileExtension),
              let query = grammar.highlightsQuery() else { return nil }
        let parser = Parser()
        guard (try? parser.setLanguage(grammar.language)) != nil else { return nil }
        self.parser = parser
        self.query = query
    }

    public func apply(to storage: NSTextStorage, theme: SyntaxTheme) {
        let range = NSRange(location: 0, length: storage.length)
        guard range.length > 0 else { return }
        let source = storage.string
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.addAttribute(.foregroundColor, value: Self.color(theme.foreground), range: range)
        guard source.utf8.count <= 1_000_000, let tree = parser.parse(source) else { return }

        let text = source as NSString
        var colors: [SyntaxTheme.Token: NSColor] = [:]
        for capture in query.execute(in: tree).resolve(with: .init(string: source)).highlights() {
            guard let token = Self.token(for: capture.name, text: text, range: capture.range) else { continue }
            let color = colors[token] ?? Self.color(theme[token])
            colors[token] = color
            storage.addAttribute(.foregroundColor, value: color, range: capture.range)
        }
    }

    private static func color(_ color: ThemeColor) -> NSColor {
        NSColor(srgbRed: CGFloat(color.red) / 255, green: CGFloat(color.green) / 255,
                blue: CGFloat(color.blue) / 255, alpha: 1)
    }

    private static func token(for name: String, text: NSString, range: NSRange) -> SyntaxTheme.Token? {
        if name == "text.title" || name.hasPrefix("markup.heading") { return .keyword }
        // Calling a capitalized name constructs a type: `HStack(...)`.
        if name == "function.call", text.substring(with: range).first?.isUppercase == true { return .type }
        switch name.split(separator: ".", maxSplits: 1).first {
        case "keyword", "conditional", "repeat", "exception", "include": return .keyword
        case "string", "character": return .string
        case "number", "float": return .number
        case "comment": return .comment
        case "type", "constructor": return .type
        case "function", "method": return .function
        case "variable", "parameter", "property", "field": return .variable
        case "member": return .member
        case "constant", "boolean": return .constant
        case "operator": return .operatorSymbol
        case "punctuation": return .punctuation
        default: return nil
        }
    }
}
