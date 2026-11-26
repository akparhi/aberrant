import AppKit
import ResonantCore
import ResonantEditor
import SwiftUI
import Testing

@MainActor
struct EditorTypingPerformanceTests {
    private static let longSource = (1...2000).map {
        String(format: "let line%04d = \"the quick brown fox jumps over the lazy dog, again and again\"", $0)
    }.joined(separator: "\n") + "\n"

    private final class Document {
        var text: String
        var state = EditorViewState()
        init(_ text: String) { self.text = text }
    }

    private struct Cost {
        /// Median wall time from the keystroke until the window has drawn the glyph.
        let glyph: Double
        /// Median main-thread CPU time per keystroke, including the highlight landing and its redraw.
        let mainThread: Double
    }

    @Test func typingInALongFileCostsAboutTheSameAsInAShortOne() async throws {
        let short = try await typingCost(in: "let x = 1\n")
        let long = try await typingCost(in: Self.longSource)
        print("typing-probe: median per keystroke, 1 line glyph \(format(short.glyph)) ms main thread " +
              "\(format(short.mainThread)) ms; 2,000 lines glyph \(format(long.glyph)) ms main thread \(format(long.mainThread)) ms")
        // Thread CPU time barely moves under machine load; the bound only catches whole-document work per keystroke.
        #expect(long.mainThread < short.mainThread * 3 + 4)
    }

    @Test func aCharacterTypedInsideAStringIsAStringBeforeTheParseLands() async throws {
        let window = makeWindow(Document(Self.longSource))
        defer { window.orderOut(nil) }
        let editor = try #require(findEditor(in: window.contentView))
        let storage = try #require(editor.textStorage)
        let typed = (storage.string as NSString).range(of: "quick").location
        let color = { storage.attribute(.foregroundColor, at: $0, effectiveRange: nil) as? NSColor }
        let string = color(typed)
        #expect(string != color(0))
        editor.setSelectedRange(NSRange(location: typed, length: 0))
        editor.insertText("Z", replacementRange: editor.selectedRange())
        #expect(color(typed) == string)
    }

    private func typingCost(in source: String, keystrokes: Int = Int(ProcessInfo.processInfo.environment["PROBE_KEYSTROKES"] ?? "") ?? 30) async throws -> Cost {
        let document = Document(source)
        let window = makeWindow(document)
        defer { window.orderOut(nil) }
        let editor = try #require(findEditor(in: window.contentView))
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        window.displayIfNeeded()
        var glyph: [Double] = []
        var mainThread: [Double] = []
        for _ in 0..<(keystrokes + 5) {
            let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let start = DispatchTime.now().uptimeNanoseconds
            editor.insertText("x", replacementRange: editor.selectedRange())
            window.displayIfNeeded()
            glyph.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            try await Task.sleep(for: .milliseconds(50))
            window.displayIfNeeded()
            mainThread.append(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - cpu) / 1_000_000)
        }
        #expect(document.text == String(repeating: "x", count: keystrokes + 5) + source)
        try expectHighlightLanded(in: editor)
        let median = { (values: [Double]) in values.dropFirst(5).sorted()[keystrokes / 2] }
        return Cost(glyph: median(glyph), mainThread: median(mainThread))
    }

    private func expectHighlightLanded(in editor: NSTextView) throws {
        let storage = try #require(editor.textStorage)
        let firstLine = (storage.string as NSString).lineRange(for: NSRange(location: 0, length: 0))
        let fresh = NSTextStorage(string: storage.attributedSubstring(from: firstLine).string)
        try #require(Highlighter(fileExtension: "swift")).apply(to: fresh, theme: theme)
        let colors = { (text: NSAttributedString, offset: Int) in text.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor }
        #expect((0..<firstLine.length).allSatisfy { colors(storage, $0) == colors(fresh, $0) }, "typed line colored like a fresh highlight")
    }

    private let theme = SyntaxTheme(background: ThemeColor(hex: 0x201B18), foreground: ThemeColor(hex: 0xEFE5D3), colors: [
        .keyword: ThemeColor(hex: 0xFF0000), .string: ThemeColor(hex: 0x00FF00),
    ])

    private func makeWindow(_ document: Document) -> NSWindow {
        NSApplication.shared.setActivationPolicy(.accessory)
        let host = NSHostingView(rootView: EditorView(
            text: Binding(get: { document.text }, set: { document.text = $0 }), theme: theme,
            viewState: Binding(get: { document.state }, set: { document.state = $0 }), fileExtension: "swift"
        ))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 900, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        return window
    }

    private func findEditor(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let editor = view as? NSTextView { return editor }
        return view.subviews.lazy.compactMap { findEditor(in: $0) }.first
    }

    private func format(_ value: Double) -> String { String(format: "%.2f", value) }
}
