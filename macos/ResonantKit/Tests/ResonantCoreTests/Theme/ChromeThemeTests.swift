import ResonantCore
import Testing

struct ChromeThemeTests {
    @Test(arguments: shippedPalettes.filter { !designedThemes.contains($0.description) })
    func shippedPaletteKeepsChromeTextReadable(_ fixture: PaletteFixture) throws {
        let palette = try fixture.palette()
        let chrome = deriveChrome(from: palette)

        #expect(chrome.background == palette.background)
        #expect(chrome.mutedForeground != chrome.background)
        #expect(chrome.mutedForeground != chrome.foreground)
        expectReadable(chrome)
    }

    @Test(arguments: shippedPalettes.filter { designedThemes.contains($0.description) })
    func designedThemeUsesItsMockTokensAsGhosttyReportsIt(_ fixture: PaletteFixture) throws {
        let shipped = try fixture.palette()
        let design: ChromeTheme = fixture.description == "Noctis" ? .noctis : .oldestHouse
        let bright = ThemeColor(hex: 0x123456)
        let blue = try #require(shipped[ansi: 4])
        let brightBlack = try #require(shipped[ansi: 8])
        // As PaletteBridge reports it: ANSI stand-ins for cursor and selection, user-retuned bright ANSI.
        let reported = try #require(TerminalPalette(
            background: shipped.background, foreground: shipped.foreground,
            cursor: blue, cursorText: shipped.background,
            selectionBackground: brightBlack, selectionForeground: shipped.foreground,
            ansi: (0..<8).compactMap { shipped[ansi: $0] } + Array(repeating: bright, count: 8)
        ))

        #expect(deriveChrome(from: shipped) == design)
        #expect(deriveChrome(from: reported) == design)
    }

    @Test func retunedBackgroundDerivesInsteadOfUsingMockTokens() throws {
        let shipped = TerminalPalette.noctis
        let darker = try #require(TerminalPalette(
            background: .init(hex: 0x03191B), foreground: shipped.foreground, cursor: shipped.cursor,
            cursorText: shipped.cursorText, selectionBackground: shipped.selectionBackground,
            selectionForeground: shipped.selectionForeground, ansi: (0..<16).compactMap { shipped[ansi: $0] }
        ))
        let chrome = deriveChrome(from: darker)

        #expect(chrome.background == darker.background)
        expectReadable(chrome)
    }

    @Test(arguments: [0x757575, 0xFEFEFE] as [UInt32])
    func lowContrastCustomPaletteGetsReadableChrome(_ hex: UInt32) throws {
        let color = ThemeColor(hex: hex)
        let palette = try #require(TerminalPalette(
            background: color, foreground: color, cursor: color, cursorText: color,
            selectionBackground: .init(hex: 0xFFFFFF), selectionForeground: color,
            ansi: Array(repeating: color, count: 16)
        ))
        let chrome = deriveChrome(from: palette)

        #expect(chrome.background == color)
        expectReadable(chrome)
    }

    private func expectReadable(_ chrome: ChromeTheme) {
        let text: [(String, ThemeColor)] = [
            ("foreground", chrome.foreground), ("strong", chrome.strongForeground), ("muted", chrome.mutedForeground), ("accent", chrome.accent),
            ("attention", chrome.attention), ("success", chrome.success), ("danger", chrome.danger),
            ("merged", chrome.merged), ("untracked", chrome.untracked),
        ]
        let surfaces: [(String, ThemeColor)] = [
            ("background", chrome.background), ("surface", chrome.surface), ("hover", chrome.hover),
            ("raised", chrome.raised), ("selection", chrome.selection),
        ]
        for (surfaceName, paper) in surfaces {
            for (textName, ink) in text {
                #expect(ColorMath.contrastRatio(ink, paper) >= 4.5, "\(textName) on \(surfaceName)")
            }
            #expect(ColorMath.contrastRatio(chrome.faintForeground, paper) >= 3, "faint on \(surfaceName)")
        }
    }

    struct PaletteFixture: Sendable, CustomStringConvertible {
        let description: String
        let hex: [UInt32]

        func palette() throws -> TerminalPalette {
            let colors = hex.map(ThemeColor.init(hex:))
            return try #require(TerminalPalette(
                background: colors[0], foreground: colors[1], cursor: colors[2], cursorText: colors[3],
                selectionBackground: colors[4], selectionForeground: colors[5], ansi: Array(colors.dropFirst(6))
            ))
        }
    }

    private static let designedThemes: Set<String> = ["Oldest House", "Noctis"]

    // Ghostty palette snapshots keep the package tests independent of a built app bundle.
    private static let shippedPalettes: [PaletteFixture] = [
        ("Oldest House", [
            0x1E1A17, 0xD6C1A6, 0xE8823F, 0x1E1A17, 0x45382F, 0xEAD6BC,
            0x2B2521, 0xE86A5C, 0xA8C266, 0xE6A748, 0x9291E6, 0xE47AA8, 0x5FBFB2, 0xC4B29B,
            0x7A6C60, 0xF0857A, 0xBAD27F, 0xF0C06C, 0xAAA9F0, 0xEF97BD, 0x7FD2C6, 0xEAD6BC,
        ]),
        ("Gruvbox Material Dark Hard", [
            0x202020, 0xDDC7A1, 0xE78A4E, 0x202020, 0x504945, 0xDDC7A1,
            0x202020, 0xEA6962, 0xA9B665, 0xD8A657, 0x7DAEA3, 0xD3869B, 0x89B482, 0xDDC7A1,
            0x5A524C, 0xEA6962, 0xA9B665, 0xD8A657, 0x7DAEA3, 0xD3869B, 0x89B482, 0xFBF1C7,
        ]),
        ("One Dark Modern Pro", [
            0x1E2227, 0xCCCCCC, 0x61AFEF, 0x1E2227, 0x2D4961, 0xFFFFFF,
            0x2B2B2B, 0xE05561, 0x8CC265, 0xD18F52, 0x4AA5F0, 0xC162DE, 0x42B3C2, 0xCCCCCC,
            0x6E7681, 0xF85149, 0xA5E075, 0xDFB186, 0x4DAAFC, 0xDE73FF, 0x4CD1E0, 0xFFFFFF,
        ]),
        ("Sweet Dracula Monokai", [
            0x211F2D, 0xD4D4D4, 0xFF79C6, 0x211F2D, 0x333B55, 0xFFFFFF,
            0x262A3B, 0xF92672, 0xA6E22E, 0xE6DB74, 0x66D9EF, 0xAE81FF, 0x8BE9FD, 0xD4D4D4,
            0x6272A4, 0xFF6188, 0xB8F04A, 0xF4EE9A, 0x8BE9FD, 0xFF79C6, 0x9FF0FF, 0xFFFFFF,
        ]),
        ("Noctis", [
            0x052529, 0xB2CACD, 0x40D4E7, 0x052529, 0x0A464D, 0xC1D4D7,
            0x324A4D, 0xE66533, 0x49E9A6, 0xE4B781, 0x49ACE9, 0xDF769B, 0x49D6E9, 0xB2CACD,
            0x4E6B6E, 0xE97749, 0x60EBB1, 0xE69533, 0x60B6EB, 0xE798B3, 0x60DBEB, 0xC1D4D7,
        ]),
        ("Gruvbox Dark", [
            0x282828, 0xEBDBB2, 0xEBDBB2, 0x282828, 0x665C54, 0xEBDBB2,
            0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
            0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
        ]),
        ("Gruvbox Dark Hard", [
            0x1D2021, 0xEBDBB2, 0xEBDBB2, 0x1D2021, 0x665C54, 0xEBDBB2,
            0x1D2021, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
            0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
        ]),
        ("Horizon", [
            0x1C1E26, 0xD5D8DA, 0x6C6F93, 0x9FA2C6, 0x6C6F93, 0x1C1E26,
            0x000000, 0xE95678, 0x29D398, 0xFAB795, 0x26BBD9, 0xEE64AC, 0x59E1E3, 0xE5E5E5,
            0x666666, 0xEC6A88, 0x3FDAA4, 0xFBC3A7, 0x3FC4DE, 0xF075B5, 0x6BE4E6, 0xE5E5E5,
        ]),
    ].map { PaletteFixture(description: $0.0, hex: $0.1) }
}
