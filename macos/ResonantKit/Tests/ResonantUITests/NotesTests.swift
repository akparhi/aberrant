import AppKit
import ResonantUI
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

    private func findEditor(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView, text.isEditable { return text }
        return view.subviews.lazy.compactMap { findEditor(in: $0) }.first
    }
}
