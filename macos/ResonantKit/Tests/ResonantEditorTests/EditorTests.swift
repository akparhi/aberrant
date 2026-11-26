import AppKit
import ResonantCore
import ResonantEditor
import SwiftUI
import Testing

@MainActor
struct EditorTests {
    @Test func editsAndRestoresSelectionAndScrollAfterReopening() throws {
        let document = Document()
        let initial = document.text
        let selection = NSRange(location: 30, length: 4)
        let saved = try autoreleasepool {
            let host = makeHost(document)
            let scroll = try #require(findScroll(in: host))
            let editor = try #require(scroll.documentView as? NSTextView)
            #expect(editor.textLayoutManager != nil)
            #expect(editor.string == initial)
            editor.insertText("Z", replacementRange: NSRange(location: 0, length: 0))
            #expect(document.text == "Z" + initial)
            editor.setSelectedRange(selection)
            scroll.contentView.scroll(to: CGPoint(x: 0, y: 100))
            #expect(document.state.selection == selection)
            #expect(document.state.scrollOffset.y == 100)
            return document.state
        }
        let host = makeHost(document)
        let scroll = try #require(findScroll(in: host))
        let editor = try #require(scroll.documentView as? NSTextView)
        #expect(editor.string == "Z" + initial)
        #expect(editor.selectedRange() == saved.selection)
        #expect(scroll.contentView.bounds.origin == saved.scrollOffset)
    }

    private final class Document {
        var text = String(repeating: "let value = \"hello\"\n", count: 200)
        var state = EditorViewState()
    }

    private func makeHost(_ document: Document) -> NSHostingView<EditorView> {
        _ = NSApplication.shared
        let theme = SyntaxTheme(background: ThemeColor(hex: 0x201B18), foreground: ThemeColor(hex: 0xEFE5D3), colors: [:])
        let host = NSHostingView(rootView: EditorView(
            text: Binding(get: { document.text }, set: { document.text = $0 }), theme: theme,
            viewState: Binding(get: { document.state }, set: { document.state = $0 })
        ))
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 240)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func findScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews {
            if let scroll = findScroll(in: subview) { return scroll }
        }
        return nil
    }
}
