import AberrantCore
import Testing

struct SyntaxThemeTests {
    private static let tokens: [SyntaxTheme.Token] = [
        .plain, .keyword, .string, .number, .comment, .type, .function, .variable, .member, .constant, .operatorSymbol,
        .punctuation,
    ]

    @Test(arguments: palettes.filter { !$0.isMocked })
    func everyTokenIsReadableOnTheBackground(_ fixture: Fixture) throws {
        let palette = try fixture.palette()
        let theme = deriveSyntax(from: palette)

        #expect(theme.background == palette.background)
        for token in Self.tokens {
            #expect(ColorMath.contrastRatio(theme[token], theme.background) >= 4.5, "\(fixture) \(token)")
        }
    }

    @Test(arguments: palettes)
    func hueTokensStayDistinctFromPlainAndComment(_ fixture: Fixture) throws {
        let theme = deriveSyntax(from: try fixture.palette())

        #expect(theme[.comment] != theme[.plain])
        #expect(theme[.keyword] != theme[.string])
    }

    @Test func mockedThemeUsesTheMockColorsExactly() throws {
        let fixture = try #require(Self.palettes.first { $0.description == "Oldest House" })
        let theme = deriveSyntax(from: try fixture.palette())

        let expected: [SyntaxTheme.Token: UInt32] = [
            .plain: 0xD6C1A6, .keyword: 0xE47AA8, .type: 0xE6A748, .number: 0x5FBFB2, .member: 0x9291E6,
            .function: 0xD6C1A6, .comment: 0x7A6C60, .punctuation: 0xA39282, .operatorSymbol: 0xA39282,
        ]
        for (token, hex) in expected {
            #expect(theme[token] == ThemeColor(hex: hex), "\(token)")
        }
    }

    @Test func derivedThemeColorsTypesWithAnsiThreeAndNumbersWithAnsiSix() throws {
        let fixture = try #require(Self.palettes.first { $0.description == "One Dark Modern Pro" })
        let theme = deriveSyntax(from: try fixture.palette())

        #expect(theme[.type] == ThemeColor(hex: 0xD18F52))
        #expect(theme[.number] == ThemeColor(hex: 0x42B3C2))
        #expect(theme[.member] == ThemeColor(hex: 0x4AA5F0))
    }

    @Test(arguments: [0x757575, 0xFEFEFE] as [UInt32])
    func flatPaletteStillGetsReadableTokens(_ hex: UInt32) throws {
        let color = ThemeColor(hex: hex)
        let palette = try #require(TerminalPalette(
            background: color, foreground: color, cursor: color, cursorText: color,
            selectionBackground: color, selectionForeground: color, ansi: Array(repeating: color, count: 16)
        ))
        let theme = deriveSyntax(from: palette)

        for token in Self.tokens {
            #expect(ColorMath.contrastRatio(theme[token], color) >= 4.5, "\(token)")
        }
    }

    struct Fixture: Sendable, CustomStringConvertible {
        let description: String
        let background: UInt32
        let foreground: UInt32
        let ansi: [UInt32]

        var isMocked: Bool { description == "Oldest House" || description == "Noctis" }

        func palette() throws -> TerminalPalette {
            try #require(TerminalPalette(
                background: .init(hex: background), foreground: .init(hex: foreground),
                cursor: .init(hex: foreground), cursorText: .init(hex: background),
                selectionBackground: .init(hex: background), selectionForeground: .init(hex: foreground),
                ansi: ansi.map(ThemeColor.init(hex:))
            ))
        }
    }

    // Ghostty palette snapshots keep the package tests independent of a built app bundle.
    static let palettes: [Fixture] = [
        Fixture(description: "Oldest House", background: 0x1E1A17, foreground: 0xD6C1A6, ansi: [
            0x2B2521, 0xE86A5C, 0xA8C266, 0xE6A748, 0x9291E6, 0xE47AA8, 0x5FBFB2, 0xC4B29B,
            0x7A6C60, 0xF0857A, 0xBAD27F, 0xF0C06C, 0xAAA9F0, 0xEF97BD, 0x7FD2C6, 0xEAD6BC,
        ]),
        Fixture(description: "Gruvbox Material Dark Hard", background: 0x202020, foreground: 0xDDC7A1, ansi: [
            0x202020, 0xEA6962, 0xA9B665, 0xD8A657, 0x7DAEA3, 0xD3869B, 0x89B482, 0xDDC7A1,
            0x5A524C, 0xEA6962, 0xA9B665, 0xD8A657, 0x7DAEA3, 0xD3869B, 0x89B482, 0xFBF1C7,
        ]),
        Fixture(description: "One Dark Modern Pro", background: 0x1E2227, foreground: 0xCCCCCC, ansi: [
            0x2B2B2B, 0xE05561, 0x8CC265, 0xD18F52, 0x4AA5F0, 0xC162DE, 0x42B3C2, 0xCCCCCC,
            0x6E7681, 0xF85149, 0xA5E075, 0xDFB186, 0x4DAAFC, 0xDE73FF, 0x4CD1E0, 0xFFFFFF,
        ]),
        Fixture(description: "Sweet Dracula Monokai", background: 0x211F2D, foreground: 0xD4D4D4, ansi: [
            0x262A3B, 0xF92672, 0xA6E22E, 0xE6DB74, 0x66D9EF, 0xAE81FF, 0x8BE9FD, 0xD4D4D4,
            0x6272A4, 0xFF6188, 0xB8F04A, 0xF4EE9A, 0x8BE9FD, 0xFF79C6, 0x9FF0FF, 0xFFFFFF,
        ]),
        Fixture(description: "Noctis", background: 0x052529, foreground: 0xB2CACD, ansi: [
            0x324A4D, 0xE66533, 0x49E9A6, 0xE4B781, 0x49ACE9, 0xDF769B, 0x49D6E9, 0xB2CACD,
            0x4E6B6E, 0xE97749, 0x60EBB1, 0xE69533, 0x60B6EB, 0xE798B3, 0x60DBEB, 0xC1D4D7,
        ]),
        Fixture(description: "Gruvbox Dark", background: 0x282828, foreground: 0xEBDBB2, ansi: [
            0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
            0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
        ]),
        Fixture(description: "Gruvbox Dark Hard", background: 0x1D2021, foreground: 0xEBDBB2, ansi: [
            0x1D2021, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
            0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
        ]),
        Fixture(description: "Horizon", background: 0x1C1E26, foreground: 0xD5D8DA, ansi: [
            0x000000, 0xE95678, 0x29D398, 0xFAB795, 0x26BBD9, 0xEE64AC, 0x59E1E3, 0xE5E5E5,
            0x666666, 0xEC6A88, 0x3FDAA4, 0xFBC3A7, 0x3FC4DE, 0xF075B5, 0x6BE4E6, 0xE5E5E5,
        ]),
    ]
}
