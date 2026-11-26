import AppKit
import ResonantUI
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

    @Test func lineHeightBecomesExtraSpacingOnlyAboveTheNaturalHeight() {
        #expect(TextStyle.prose.lineSpacing > 0)
        #expect(TextStyle.projectInitial.lineSpacing == 0)
        #expect(TextStyle.body.lineSpacing == 0)
    }
}
