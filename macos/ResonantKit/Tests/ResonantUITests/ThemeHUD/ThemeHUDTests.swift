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

    @Test func themeOutsideTheCycleHasNoPosition() {
        let stray = ThemePair(ghostty: "Solarized", claude: "solarized")
        #expect(ThemeCyclePosition(current: stray, themes: ThemeCatalog.defaults) == nil)
    }
}
