import AppKit
import ResonantCore
import SwiftUI

struct NotesEditor: NSViewRepresentable {
    @Binding var content: String
    let chrome: ChromeTheme

    func makeCoordinator() -> Coordinator { Coordinator(content: $content, chrome: chrome) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.drawsBackground = false
        text.isRichText = false
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.setAccessibilityLabel("Project scratchpad")
        text.delegate = context.coordinator
        scroll.documentView = text
        context.coordinator.update(text, content: $content, chrome: chrome)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        context.coordinator.update(text, content: $content, chrome: chrome)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        private var content: Binding<String>
        private var chrome: ChromeTheme

        init(content: Binding<String>, chrome: ChromeTheme) {
            self.content = content
            self.chrome = chrome
        }

        func update(_ text: NSTextView, content: Binding<String>, chrome: ChromeTheme) {
            self.content = content
            let themeChanged = self.chrome != chrome
            self.chrome = chrome
            let incoming = content.wrappedValue
            if text.string != incoming {
                let selection = text.selectedRange()
                text.textStorage?.mutableString.setString(incoming)
                let length = incoming.utf16.count
                let start = min(selection.location, length)
                text.setSelectedRange(NSRange(location: start, length: min(selection.length, length - start)))
                style(text)
            } else if themeChanged || text.typingAttributes[.font] == nil {
                style(text)
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let text = notification.object as? NSTextView else { return }
            if !text.hasMarkedText() { style(text) }
            content.wrappedValue = text.string
        }

        private func style(_ text: NSTextView) {
            guard let storage = text.textStorage else { return }
            let source = storage.string
            let base: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: NSColor(chrome.foreground.swiftUIColor),
            ]
            text.insertionPointColor = NSColor(chrome.accent.swiftUIColor)
            storage.beginEditing()
            storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
            for heading in source.matches(of: #/(?m)^#{1,6}[ \t]+[^\r\n]+/#) {
                let size: CGFloat = heading.output.hasPrefix("##") ? 13 : 15
                storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .semibold),
                                     range: NSRange(heading.range, in: source))
            }
            for task in source.matches(of: #/(?m)^[ \t]*[-*+] \[[xX]\][^\r\n]*/#) {
                storage.addAttribute(.foregroundColor, value: NSColor(chrome.mutedForeground.swiftUIColor),
                                     range: NSRange(task.range, in: source))
            }
            for code in source.matches(of: #/`[^`\r\n]+`/#) {
                storage.addAttributes([
                    .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                    .backgroundColor: NSColor(chrome.raised.swiftUIColor),
                ], range: NSRange(code.range, in: source))
            }
            storage.endEditing()
            text.typingAttributes = base
        }
    }
}
