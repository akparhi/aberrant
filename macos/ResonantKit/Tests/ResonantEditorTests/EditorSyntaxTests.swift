import AppKit
import ResonantCore
import ResonantEditor
import Testing

@MainActor
struct EditorSyntaxTests {
    private let theme = SyntaxTheme(background: ThemeColor(hex: 0), foreground: ThemeColor(hex: 0xFFFFFF), colors: [
        .keyword: ThemeColor(hex: 0xFF0000),
        .comment: ThemeColor(hex: 0xFF0000),
        .number: ThemeColor(hex: 0xFF0000),
    ])

    private let red = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    private let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)

    @Test(arguments: [
        ("swift", "// Swift"), ("ts", "// TypeScript"), ("tsx", "// TSX"), ("js", "// JavaScript"),
        ("json", "42"), ("md", "# Markdown"), ("yaml", "# YAML"), ("sh", "# Bash"),
        ("py", "# Python"), ("go", "// Go"), ("rs", "// Rust"), ("zig", "// Zig"),
    ])
    func colorsSourceFromTheTheme(fileExtension: String, source: String) throws {
        let highlighter = try #require(Highlighter(fileExtension: fileExtension))
        let storage = NSTextStorage(string: source)
        highlighter.apply(to: storage, theme: theme)
        #expect(color(in: storage, at: storage.length - 1) == red)
    }

    @Test func swiftColorsMemberAccessButNotArgumentLabelsOrCalls() throws {
        let highlighter = try #require(Highlighter(fileExtension: "swift"))
        let source = "VStack(alignment: .leading) { Text(project.name).overlay(x) }" as NSString
        let storage = NSTextStorage(string: source as String)
        let theme = SyntaxTheme(background: ThemeColor(hex: 0), foreground: ThemeColor(hex: 0xFFFFFF), colors: [.member: ThemeColor(hex: 0xFF0000)])
        highlighter.apply(to: storage, theme: theme)

        #expect(color(in: storage, at: source.range(of: "leading").location) == red)
        #expect(color(in: storage, at: source.range(of: "name").location) == red)
        #expect(color(in: storage, at: source.range(of: "alignment").location) == white)
        #expect(color(in: storage, at: source.range(of: "overlay").location) == white)
    }

    @Test func swiftColorsAnImportedModuleAsAType() throws {
        let highlighter = try #require(Highlighter(fileExtension: "swift"))
        let source = "import SwiftUI\nimport os.log" as NSString
        let storage = NSTextStorage(string: source as String)
        let theme = SyntaxTheme(background: ThemeColor(hex: 0), foreground: ThemeColor(hex: 0xFFFFFF), colors: [.type: ThemeColor(hex: 0xFF0000)])
        highlighter.apply(to: storage, theme: theme)

        #expect(color(in: storage, at: source.range(of: "SwiftUI").location) == red)
        #expect(color(in: storage, at: source.range(of: "log").location) == red)
        #expect(color(in: storage, at: 0) == white)
    }

    @Test func largeDocumentsUsePlainForeground() throws {
        let highlighter = try #require(Highlighter(fileExtension: "swift"))
        let source = "//" + String(repeating: "é", count: 500_000)
        let storage = NSTextStorage(string: source, attributes: [.foregroundColor: NSColor.red])
        highlighter.apply(to: storage, theme: theme)
        #expect(storage.string == source)
        #expect(color(in: storage, at: 0) == white)
        #expect(color(in: storage, at: storage.length - 1) == white)
    }

    @Test func releasesHighlighterAndTextStorageWhenDocumentCloses() throws {
        weak var closedHighlighter: Highlighter?
        weak var closedStorage: NSTextStorage?
        try autoreleasepool {
            let highlighter = try #require(Highlighter(fileExtension: "json"))
            let storage = NSTextStorage(string: "[42]")
            closedHighlighter = highlighter
            closedStorage = storage
            highlighter.apply(to: storage, theme: theme)
            try #require(color(in: storage, at: 1) == red)
        }
        #expect(closedHighlighter == nil)
        #expect(closedStorage == nil)
    }

    private func color(in storage: NSTextStorage, at offset: Int) -> NSColor? {
        (storage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB)
    }
}
