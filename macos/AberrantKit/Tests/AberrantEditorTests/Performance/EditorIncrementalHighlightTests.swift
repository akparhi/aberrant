import AppKit
import AberrantCore
import AberrantEditor
import Testing

@MainActor
struct EditorIncrementalHighlightTests {
    private let theme = SyntaxTheme(background: ThemeColor(hex: 0), foreground: ThemeColor(hex: 0xFFFFFF), colors: [
        .keyword: ThemeColor(hex: 0xFF0000), .string: ThemeColor(hex: 0x00FF00), .comment: ThemeColor(hex: 0x0000FF),
        .number: ThemeColor(hex: 0xFFFF00), .type: ThemeColor(hex: 0x00FFFF),
    ])

    private static let source = (1...40).map {
        "let value\($0) = \"text \($0)\" // note \($0)\nfunc run\($0)() -> Int { return \($0) }"
    }.joined(separator: "\n") + "\n"

    struct Edit: CustomTestStringConvertible {
        let name: String
        let changes: [(find: String, replacement: String)]
        var testDescription: String { name }
    }

    @Test(arguments: [
        Edit(name: "a letter inside an identifier", changes: [("value12", "valuex12")]),
        Edit(name: "a block comment opened above later lines", changes: [("let value10", "/*let value10")]),
        Edit(name: "a block comment opened and closed again", changes: [("let value10", "/*let value10"), ("/*", "")]),
        Edit(name: "a block comment closed lines below", changes: [("let value10", "/*let value10"), ("func run12", "*/func run12")]),
        Edit(name: "a closed block comment reopened", changes: [
            ("let value10", "/*let value10"), ("func run12", "*/func run12"), ("*/", ""),
        ]),
        Edit(name: "an unterminated string", changes: [("let value5 = ", "let value5 = \"")]),
        Edit(name: "a selection across lines replaced", changes: [("= \"text 3\" // note 3\nfunc run3", "= 3\nstruct S")]),
        Edit(name: "a keyword typed into a word", changes: [("value20", "letvalue20"), ("letvalue20", "let value20")]),
    ], [false, true])
    func editsColorLikeAFreshHighlight(edit: Edit, waitingBetweenEdits: Bool) async throws {
        let highlighter = try #require(Highlighter(fileExtension: "swift"))
        let storage = NSTextStorage(string: Self.source)
        highlighter.apply(to: storage, theme: theme)
        for change in edit.changes {
            let range = (storage.string as NSString).range(of: change.find)
            try #require(range.location != NSNotFound)
            storage.replaceCharacters(in: range, with: change.replacement)
            highlighter.applyEdits(to: storage, theme: theme)
            if waitingBetweenEdits { try await expectColorsSettle(storage) }
        }
        try await expectColorsSettle(storage)
    }

    @Test func editsBeforeOneHighlightAreAllColored() async throws {
        let highlighter = try #require(Highlighter(fileExtension: "swift"))
        let storage = NSTextStorage(string: Self.source)
        highlighter.apply(to: storage, theme: theme)
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: "// ")
        storage.replaceCharacters(in: NSRange(location: storage.length - 1, length: 0), with: "\nlet tail = 9")
        highlighter.applyEdits(to: storage, theme: theme)
        try await expectColorsSettle(storage)
    }

    /// Waits up to 5 s for the background parse, then expects the colors a fresh highlight of the same text gives.
    private func expectColorsSettle(_ storage: NSTextStorage) async throws {
        let fresh = NSTextStorage(string: storage.string)
        try #require(Highlighter(fileExtension: "swift")).apply(to: fresh, theme: theme)
        let firstMismatch = { (0..<storage.length).first { colorAt($0, in: storage) != colorAt($0, in: fresh) } }
        var waits = 0
        while firstMismatch() != nil, waits < 500 {
            try await Task.sleep(for: .milliseconds(10))
            waits += 1
        }
        let mismatch = firstMismatch()
        #expect(mismatch == nil, "first differing color at offset \(mismatch ?? -1)")
    }

    private func colorAt(_ offset: Int, in storage: NSTextStorage) -> NSColor? {
        storage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
    }
}
