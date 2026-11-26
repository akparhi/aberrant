import AppKit
import ResonantUI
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

    /// Heights of the matching text nodes in `resonant/parity/specs` (vSBsl, UogPC). AppKit's own lines are
    /// 14, 14, 15 and 15 pt tall for these four.
    @available(macOS 26, *)
    @MainActor
    @Test(arguments: [
        (TextStyle.monoDetail, "scratchpad.md", CGFloat(15)),
        (TextStyle.detail, "New commits pushed", 13),
        (TextStyle.comment, "Fixing swift-test, then merging.", 17),
        (TextStyle.comment, "First line\nSecond line", 34),
    ])
    func textIsAsTallAsTheMockLines(style: TextStyle, text: String, mockHeight: CGFloat) {
        let view = NSHostingView(rootView: Text(verbatim: text).textStyle(style).fixedSize())
        #expect(view.fittingSize.height == mockHeight)
    }
}
