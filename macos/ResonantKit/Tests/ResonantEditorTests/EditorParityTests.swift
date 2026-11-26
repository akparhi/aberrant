import AppKit
import ResonantCore
import ResonantEditor
import SwiftUI
import Testing

/// The s0vi9 mock's editor: 25 pt rows and syntax colors in the file tab.
@MainActor
struct EditorParityTests {
    private let theme = SyntaxTheme(background: ThemeColor(hex: 0x1E1A17), foreground: ThemeColor(hex: 0xD6C1A6), colors: [
        .keyword: ThemeColor(hex: 0xE47AA8),
        .type: ThemeColor(hex: 0xE6A748),
    ])
    private let source = "import SwiftUI\n\nlet row = HStack(spacing: 10)\n"

    @Test func colorsSwiftKeywordsAndTypeCallsInTheOpenFile() throws {
        let editor = try #require(textView(in: host(fileExtension: "swift")))
        let storage = try #require(editor.textStorage)
        #expect(color(in: storage, at: 0) == NSColor(srgbRed: 0xE4 / 255, green: 0x7A / 255, blue: 0xA8 / 255, alpha: 1))
        let call = (source as NSString).range(of: "HStack").location
        #expect(color(in: storage, at: call) == NSColor(srgbRed: 0xE6 / 255, green: 0xA7 / 255, blue: 0x48 / 255, alpha: 1))
    }

    @Test func linesAre25PointsApart() throws {
        let editor = try #require(textView(in: host(fileExtension: nil)))
        let layout = try #require(editor.textLayoutManager)
        var tops: [CGFloat] = []
        layout.enumerateTextLayoutFragments(from: nil, options: [.ensuresLayout]) { fragment in
            tops.append(fragment.layoutFragmentFrame.minY)
            return true
        }
        #expect(tops.count >= 3)
        #expect(zip(tops, tops.dropFirst()).allSatisfy { $1 - $0 == 25 })
    }

    private func host(fileExtension: String?) -> NSView {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: EditorView(text: .constant(source), theme: theme,
                                                      viewState: .constant(EditorViewState()), fileExtension: fileExtension))
        host.frame = NSRect(x: 0, y: 0, width: 500, height: 240)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func textView(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        return view.subviews.lazy.compactMap(textView(in:)).first
    }

    private func color(in storage: NSTextStorage, at offset: Int) -> NSColor? {
        (storage.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor)?.usingColorSpace(.sRGB)
    }
}
