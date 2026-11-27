import AppKit
import AberrantCore
import SwiftUI

extension EditorSurface {
    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        private weak var editor: EditorTextView?
        private weak var scroll: NSScrollView?
        private var text: Binding<String>?
        private var state: Binding<EditorViewState>?
        private var appliedState: EditorViewState?
        private var theme: SyntaxTheme?
        private var chrome: ChromeTheme?
        private var fonts: EditorFonts?
        private let highlighter: Highlighter?
        private let documentUndo = UndoManager()
        private var updating = false

        init(highlighter: Highlighter?) {
            self.highlighter = highlighter
        }

        func connect(_ editor: EditorTextView, to scroll: NSScrollView) {
            self.editor = editor
            self.scroll = scroll
            editor.delegate = self
            scroll.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrollChanged),
                                                   name: NSView.boundsDidChangeNotification, object: scroll.contentView)
            for name: NSNotification.Name in [.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(undoChanged), name: name, object: documentUndo)
            }
        }

        func update(text: Binding<String>, state: Binding<EditorViewState>, theme: SyntaxTheme, chrome: ChromeTheme?,
                    fonts: EditorFonts) {
            guard let editor, let scroll else { return }
            self.text = text
            self.state = state
            updating = true
            defer { updating = false }
            let restyled = self.theme != theme || self.chrome != chrome || self.fonts != fonts
            if restyled {
                editor.apply(theme, chrome: chrome, fonts: fonts)
                scroll.backgroundColor = editor.backgroundColor
                self.theme = theme
                self.chrome = chrome
                self.fonts = fonts
            }
            let replaced = editor.string != text.wrappedValue
            if replaced {
                editor.breakUndoCoalescing()
                documentUndo.removeAllActions()
                editor.string = text.wrappedValue
                editor.gutter.update(text.wrappedValue)
                editor.needsDisplay = true
            }
            if restyled || replaced, let storage = editor.textStorage {
                storage.setAttributes(editor.baseAttributes, range: NSRange(location: 0, length: storage.length))
                highlighter?.apply(to: storage, theme: theme)
            }
            let target = state.wrappedValue
            if replaced || appliedState != target {
                let length = (editor.string as NSString).length
                let start = min(max(target.selection.location, 0), length)
                editor.setSelectedRange(NSRange(location: start, length: min(max(target.selection.length, 0), length - start)))
                if target.scrollOffset != scroll.contentView.bounds.origin {
                    scroll.layoutSubtreeIfNeeded()
                    editor.textLayoutManager?.textViewportLayoutController.layoutViewport()
                    scroll.contentView.scroll(to: target.scrollOffset)
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                appliedState = target
            }
        }

        func disconnect() {
            editor?.delegate = nil
            documentUndo.removeAllActions()
            text = nil
            state = nil
            editor = nil
            scroll = nil
        }

        func undoManager(for view: NSTextView) -> UndoManager? { documentUndo }

        func textDidChange(_ notification: Notification) {
            guard !updating, let editor, let text else { return }
            if let theme, let storage = editor.textStorage { highlighter?.applyEdits(to: storage, theme: theme) }
            if text.wrappedValue != editor.string { text.wrappedValue = editor.string }
            saveState()
        }

        func textViewDidChangeSelection(_ notification: Notification) { saveState() }

        @objc private func scrollChanged() { saveState() }

        /// A TextKit 2 text view changes its text on undo and redo without calling `didChangeText`, which would leave
        /// the binding on the old text and the next update would put that text back and clear the stack.
        @objc private func undoChanged() { editor?.didChangeText() }

        private func saveState() {
            guard !updating, let editor, let scroll, let state else { return }
            let current = EditorViewState(selection: editor.selectedRange(), scrollOffset: scroll.contentView.bounds.origin)
            appliedState = current
            if state.wrappedValue != current { state.wrappedValue = current }
        }
    }
}
