import AppKit
import AberrantCore
import AberrantEditor
import SwiftUI
import Testing

/// ⌘Z and ⇧⌘Z as the window delivers them: a key equivalent to the focused editor, not a menu item.
@MainActor
struct EditorUndoTests {
    @Test func commandZUndoesTypingAndShiftCommandZRedoesIt() throws {
        let document = Document(text: "let a = 1\n")
        let (window, editor) = try mount(document)
        editor.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        editor.insertText("y", replacementRange: NSRange(location: 1, length: 0))
        #expect(document.text == "xylet a = 1\n")

        #expect(window.performKeyEquivalent(with: key(.command)))
        #expect(editor.string == "let a = 1\n")
        #expect(document.text == "let a = 1\n")

        #expect(window.performKeyEquivalent(with: key([.command, .shift])))
        #expect(document.text == "xylet a = 1\n")
    }

    @Test func undoAfterAReloadStopsAtTheReloadedText() throws {
        let document = Document(text: "old\n")
        let (window, editor) = try mount(document)
        editor.insertText("x", replacementRange: NSRange(location: 0, length: 0))
        document.text = "new\n"
        document.host.rootView = document.view
        document.host.layoutSubtreeIfNeeded()
        #expect(editor.string == "new\n")

        editor.insertText("y", replacementRange: NSRange(location: 0, length: 0))
        #expect(window.performKeyEquivalent(with: key(.command)))
        #expect(document.text == "new\n")
        #expect(editor.undoManager?.canUndo == false)
    }

    @MainActor private final class Document {
        var text: String
        var state = EditorViewState()
        lazy var host = NSHostingView(rootView: view)

        init(text: String) { self.text = text }

        var view: EditorView {
            let theme = SyntaxTheme(background: ThemeColor(hex: 0x201B18), foreground: ThemeColor(hex: 0xEFE5D3), colors: [:])
            return EditorView(text: Binding(get: { self.text }, set: { self.text = $0 }), theme: theme,
                              viewState: Binding(get: { self.state }, set: { self.state = $0 }))
        }
    }

    /// The window is never ordered in, so it stays off screen and never becomes key.
    private func mount(_ document: Document) throws -> (NSWindow, NSTextView) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 240), styleMask: [.titled],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = document.host
        document.host.layoutSubtreeIfNeeded()
        let editor = try #require(textView(in: document.host))
        #expect(window.makeFirstResponder(editor))
        return (window, editor)
    }

    private func key(_ modifiers: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0,
                         context: nil, characters: "z", charactersIgnoringModifiers: "z", isARepeat: false, keyCode: 6)!
    }

    private func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap(textView(in:)).first
    }
}
