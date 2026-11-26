import ResonantCore
@testable import ResonantUI
import Testing

struct ProjectPaletteTests {
    /// z7betm draws the fixture projects in these three colours: icon tiles, the selected tab's top bar, the empty-project folder.
    @Test(arguments: [("purple", 0xC08AE0), ("green", 0xA8C266), ("navy", 0x5B7FC9)] as [(String, UInt32)])
    func namedColourDrawsTheMockHex(name: String, hex: UInt32) {
        #expect(ProjectColor.named(name).themeColor == ThemeColor(hex: hex))
    }
}
