import AppKit
import AberrantUI
import SwiftUI
import Testing

struct TypographyTests {
    @Test(arguments: [
        (TextStyle.secondary, "Inter-Regular"),
        (TextStyle.control, "Inter-Medium"),
        (TextStyle.bodyStrong, "Inter-SemiBold"),
        (TextStyle.projectInitial, "Inter-Bold"),
        (TextStyle.monoDetail, "JetBrainsMono-Regular"),
        (TextStyle.monoStatus, "JetBrainsMono-SemiBold"),
    ])
    func bundledFontResolves(style: TextStyle, postScriptName: String) {
        #expect(style.nsFont.fontName == postScriptName)
        #expect(style.nsFont.pointSize == style.size)
    }

    /// Heights of the matching text nodes in `aberrant/parity/specs` (vSBsl, UogPC).
    @available(macOS 26, *)
    @MainActor
    @Test(arguments: [
        (TextStyle.monoDetail, "scratchpad.md", CGFloat(18)),
        (TextStyle.detail, "New commits pushed", 16),
        (TextStyle.comment, "Fixing swift-test, then merging.", 20),
        (TextStyle.comment, "First line\nSecond line", 40),
    ])
    func textIsAsTallAsTheMockLines(style: TextStyle, text: String, mockHeight: CGFloat) {
        let view = NSHostingView(rootView: Text(verbatim: text).textStyle(style).fixedSize())
        #expect(view.fittingSize.height == mockHeight)
    }
}
