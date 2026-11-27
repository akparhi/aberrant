import AppKit
@testable import AberrantUI
import SwiftUI
import Testing

@MainActor
struct NotesViewTests {
    @Test func nativeEditsKeepMarkdownSourceAndExternalAppendKeepsSelection() throws {
        var content = "# First\nA note with `code`."
        let binding = Binding(get: { content }, set: { content = $0 })
        let host = NSHostingView(rootView: NotesView(content: binding, saveState: .saved))
        host.frame.size = CGSize(width: 250, height: 180)
        host.layoutSubtreeIfNeeded()
        let text = try #require(findEditor(in: host))

        text.insertText("🌿 ", replacementRange: NSRange(location: 2, length: 0))
        #expect(content == "# 🌿 First\nA note with `code`.")

        let selection = NSRange(location: 2, length: 2)
        text.setSelectedRange(selection)
        content += "\n- [x] Appended remotely"
        host.rootView = NotesView(content: binding, saveState: .unsaved)
        host.layoutSubtreeIfNeeded()
        #expect(text.string == "# 🌿 First\nA note with `code`.\n- [x] Appended remotely")
        #expect(text.selectedRange() == selection)
    }

    @Test func longParagraphWrapsInsideThePanel() throws {
        let content = String(repeating: "A few words of prose. ", count: 8)
        let host = NSHostingView(rootView: NotesView(content: .constant(content), saveState: .saved))
        host.frame.size = CGSize(width: 180, height: 200)
        host.layoutSubtreeIfNeeded()
        let text = try #require(findEditor(in: host))
        let layout = try #require(text.layoutManager)
        let container = try #require(text.textContainer)
        layout.ensureLayout(for: container)
        let firstLine = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
        let lastLine = layout.lineFragmentRect(forGlyphAt: layout.numberOfGlyphs - 1, effectiveRange: nil)
        #expect(firstLine.minY < lastLine.minY)
        #expect(layout.usedRect(for: container).width <= host.bounds.width)
    }

    @Test func listMarkersAreHiddenAndTextStartsWhereTheMockPutsIt() throws {
        let content = "- [x] Done\n- [ ] Open\n- Bullet"
        let host = NSHostingView(rootView: NotesView(content: .constant(content), saveState: .saved))
        host.frame.size = CGSize(width: 320, height: 200)
        host.layoutSubtreeIfNeeded()
        let text = try #require(findEditor(in: host))
        let layout = try #require(text.layoutManager)
        layout.ensureLayout(for: try #require(text.textContainer))
        let source = text.string as NSString
        func start(of word: String) -> CGFloat {
            layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: source.range(of: word).location)).x
        }
        #expect(abs(start(of: "Done") - 21) < 0.5)
        #expect(abs(start(of: "Open") - 20) < 0.5)
        // The mock sets "•" and two spaces of Inter 14.5 before the text.
        #expect(abs(start(of: "Bullet") - 16.3) < 0.5)
        #expect(text.string == content)
    }

    @Test func blankLinesBetweenBlocksAddNoSpaceBeyondTheParagraphGap() throws {
        func top(of word: String, in content: String) throws -> CGFloat {
            let host = NSHostingView(rootView: NotesView(content: .constant(content), saveState: .saved))
            host.frame.size = CGSize(width: 320, height: 300)
            host.layoutSubtreeIfNeeded()
            let text = try #require(findEditor(in: host))
            let layout = try #require(text.layoutManager)
            layout.ensureLayout(for: try #require(text.textContainer))
            let glyph = layout.glyphIndexForCharacter(at: (text.string as NSString).range(of: word).location)
            return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        }
        let tight = "# Title\nA paragraph.\n## Next\n- Bullet"
        let spaced = "# Title\n\nA paragraph.\n\n## Next\n\n- Bullet"
        #expect(try top(of: "Bullet", in: spaced) == top(of: "Bullet", in: tight))
    }

    /// Mock s0vi9 "Notes body": each block's top, and pen.dev centres a font's ascent and descent in its line box.
    @Test func blocksSitOnTheMockBaselines() throws {
        let content = """
            # Aberrant panel
            Code on top, work below. The divider is draggable.
            ## Next
            - Persist the divider position per window
            - Ask Claude to wire the PR chip into the row
            ## Checklist
            """
        let host = NSHostingView(rootView: NotesView(content: .constant(content), saveState: .saved))
        host.frame.size = CGSize(width: 320, height: 300)
        host.layoutSubtreeIfNeeded()
        let text = try #require(findEditor(in: host))
        let layout = try #require(text.layoutManager)
        layout.ensureLayout(for: try #require(text.textContainer))
        func baseline(of word: String) -> CGFloat {
            let glyph = layout.glyphIndexForCharacter(at: (text.string as NSString).range(of: word).location)
            return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + layout.location(forGlyphAt: glyph).y
        }
        func penBaseline(top: CGFloat, _ style: TextStyle) -> CGFloat {
            let font = style.nsFont
            return top + (style.lineBox - (font.ascender - font.descender)) / 2 + font.ascender
        }
        let blocks: [(String, CGFloat, TextStyle)] = [
            ("Aberrant", 0, .noteTitle), ("Code", 30, .body), ("Next", 74, .projectNameSelected), ("Persist", 101, .body), ("Checklist", 171, .projectNameSelected),
        ]
        for (word, top, style) in blocks {
            let mock = penBaseline(top: top, style)
            #expect(abs(baseline(of: word) - mock) < 0.25, "\(word): baseline \(baseline(of: word)), mock \(mock)")
        }
    }

    private func findEditor(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, text.isEditable { return text }
        return view.subviews.lazy.compactMap { findEditor(in: $0) }.first
    }
}
