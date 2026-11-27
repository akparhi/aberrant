import AppKit
import AberrantCore
import SwiftTreeSitter

/// Create one highlighter per live document and release it when the editor closes.
@MainActor
public final class Highlighter: NSObject {
    private static let sizeLimit = 1_000_000

    private let parser: Parser
    private let background: BackgroundParser
    private let query: Query
    private var tree: MutableTree?
    private weak var observed: NSTextStorage?
    private var edited: NSRange?
    private var revision = 0
    private var isParsing = false

    public init?(fileExtension: String) {
        guard let grammar = EditorGrammar(fileExtension: fileExtension),
              let query = grammar.highlightsQuery(),
              let background = BackgroundParser(language: grammar.language) else { return nil }
        let parser = Parser()
        guard (try? parser.setLanguage(grammar.language)) != nil else { return nil }
        self.parser = parser
        self.background = background
        self.query = query
        super.init()
    }

    /// Highlights the whole text, and from then on tracks its edits for `applyEdits(to:theme:)`.
    public func apply(to storage: NSTextStorage, theme: SyntaxTheme) {
        track(storage)
        edited = nil
        revision += 1
        let source = storage.string
        tree = source.utf8.count <= Self.sizeLimit ? parser.parse(source) : nil
        let whole = NSRange(location: 0, length: storage.length)
        color(whole, of: storage, theme: theme)
        // Left to fix lazily, the whole text stays invalid and every keystroke pays to fix a long stretch of it.
        storage.ensureAttributesAreFixed(in: whole)
    }

    /// Recolors only what the edits since the last highlight changed. The parse runs off the main thread, so a
    /// keystroke in a long file costs no more than one in a short file; the colors land when the parse does.
    public func applyEdits(to storage: NSTextStorage, theme: SyntaxTheme) {
        guard !isParsing, edited != nil else { return }
        guard storage === observed, let old = tree?.copy() else { return apply(to: storage, theme: theme) }
        isParsing = true
        let parsed = revision
        background.parse(old, text: storage.string) { [weak self] new, changed in
            Task { @MainActor in self?.finish(new, changed: changed, revision: parsed, theme: theme) }
        }
    }

    private func finish(_ new: Tree?, changed: [NSRange], revision parsed: Int, theme: SyntaxTheme) {
        isParsing = false
        guard let storage = observed else { return }
        // Edits made during the parse moved `tree` but not `new`, so parse again from `tree`.
        guard parsed == revision else { return applyEdits(to: storage, theme: theme) }
        guard let new = new?.mutableCopy(), let edited else { return apply(to: storage, theme: theme) }
        tree = new
        self.edited = nil
        let text = storage.string as NSString
        let end = min(edited.upperBound, text.length)
        let start = min(edited.location, end)
        let range = changed.reduce(text.lineRange(for: NSRange(location: start, length: end - start)), NSUnionRange)
        color(range, of: storage, theme: theme)
    }

    private func track(_ storage: NSTextStorage) {
        guard observed !== storage else { return }
        if let observed {
            NotificationCenter.default.removeObserver(self, name: NSTextStorage.didProcessEditingNotification, object: observed)
        }
        observed = storage
        NotificationCenter.default.addObserver(self, selector: #selector(storageDidProcessEditing),
                                               name: NSTextStorage.didProcessEditingNotification, object: storage)
    }

    @objc private func storageDidProcessEditing(_ notification: Notification) {
        guard let storage = notification.object as? NSTextStorage, storage.editedMask.contains(.editedCharacters) else { return }
        let range = storage.editedRange
        let delta = storage.changeInLength
        // Tree-sitter only needs points for line-relative queries, which highlighting never runs.
        tree?.edit(InputEdit(startByte: range.location * 2, oldEndByte: (range.upperBound - delta) * 2,
                             newEndByte: range.upperBound * 2, startPoint: .zero, oldEndPoint: .zero, newEndPoint: .zero))
        revision += 1
        guard let previous = edited else { return edited = range }
        let previousEnd = previous.upperBound >= range.location ? previous.upperBound + delta : previous.upperBound
        let start = min(previous.location, range.location)
        edited = NSRange(location: start, length: max(previousEnd, range.upperBound) - start)
    }

    private func color(_ range: NSRange, of storage: NSTextStorage, theme: SyntaxTheme) {
        guard range.length > 0 else { return }
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.addAttribute(.foregroundColor, value: Self.color(theme.foreground), range: range)
        guard let tree else { return }

        let source = storage.string
        let text = source as NSString
        let cursor = query.execute(in: tree)
        cursor.setRange(range)
        var colors: [SyntaxTheme.Token: NSColor] = [:]
        for capture in cursor.resolve(with: .init(string: source)).highlights() {
            let clipped = NSIntersectionRange(capture.range, range)
            guard clipped.length > 0, let token = Self.token(for: capture.name, text: text, range: capture.range) else { continue }
            let color = colors[token] ?? Self.color(theme[token])
            colors[token] = color
            storage.addAttribute(.foregroundColor, value: color, range: clipped)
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

/// Parses on its own serial queue, the only place its parser is used.
private final class BackgroundParser: @unchecked Sendable {
    private let parser = Parser()
    private let queue = DispatchQueue(label: "aberrant.editor.highlighter", qos: .userInitiated)

    init?(language: Language) {
        guard (try? parser.setLanguage(language)) != nil else { return nil }
    }

    func parse(_ old: Tree, text: String, then done: @escaping @Sendable (Tree?, [NSRange]) -> Void) {
        queue.async {
            guard let new = self.parser.parse(tree: old, string: text)?.copy() else { return done(nil, []) }
            done(new, old.changedRanges(from: new).map {
                NSRange(location: Int($0.bytes.lowerBound) / 2, length: Int($0.bytes.count) / 2)
            })
        }
    }
}
