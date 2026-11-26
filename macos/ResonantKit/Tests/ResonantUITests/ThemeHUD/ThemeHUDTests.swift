import CoreGraphics
import ResonantCore
import ResonantUI
import Testing

struct ThemeHUDTests {
    @Test func lastThemeCountsEightOfEightAndWrapsToTheFirst() throws {
        let themes = ThemeCatalog.defaults
        let position = try #require(ThemeCyclePosition(current: themes[7], themes: themes))
        #expect(position.counter == "8 / 8")
        #expect(position.next.ghostty == "Oldest House")
    }

    @Test func firstThemeNamesTheSecondAsNext() throws {
        let themes = ThemeCatalog.defaults
        let position = try #require(ThemeCyclePosition(current: themes[0], themes: themes))
        #expect(position.counter == "1 / 8")
        #expect(position.next.ghostty == "Gruvbox Dark")
    }

    @Test(arguments: [
        (CGFloat(1152), CGFloat(352)), // c4F9HF: window x 640 with the 288 pt sidebar
        (CGFloat(2000), CGFloat(1200)),
        (CGFloat(600), CGFloat(0)),
        (CGFloat(400), CGFloat(0)),
    ])
    func hudLeadingEdge(contentWidth: CGFloat, leading: CGFloat) {
        let trailing = ThemeHUDView.trailingInset(in: contentWidth)
        #expect(max(0, contentWidth - trailing - ThemeHUDView.width) == leading)
    }

    @Test func themeOutsideTheCycleHasNoPosition() {
        let stray = ThemePair(ghostty: "Solarized", claude: "solarized")
        #expect(ThemeCyclePosition(current: stray, themes: ThemeCatalog.defaults) == nil)
    }
}
