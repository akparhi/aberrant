public struct TerminalPalette: Equatable, Sendable {
    public let background: ThemeColor
    public let foreground: ThemeColor
    public let cursor: ThemeColor
    public let cursorText: ThemeColor
    public let selectionBackground: ThemeColor
    public let selectionForeground: ThemeColor

    private let ansi: [ThemeColor]

    public init?(
        background: ThemeColor, foreground: ThemeColor, cursor: ThemeColor, cursorText: ThemeColor,
        selectionBackground: ThemeColor, selectionForeground: ThemeColor, ansi: [ThemeColor]
    ) {
        guard ansi.count == 16 else { return nil }
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.cursorText = cursorText
        self.selectionBackground = selectionBackground
        self.selectionForeground = selectionForeground
        self.ansi = ansi
    }

    public subscript(ansi index: Int) -> ThemeColor? {
        ansi.indices.contains(index) ? ansi[index] : nil
    }
}

extension TerminalPalette {
    public static let oldestHouse = fixture(
        background: 0x1E1A17,
        foreground: 0xD6C1A6,
        cursor: 0xE8823F,
        cursorText: 0x1E1A17,
        selection: (0x45382F, 0xEAD6BC),
        ansi: [
            0x2B2521, 0xE86A5C, 0xA8C266, 0xE6A748, 0x9291E6, 0xE47AA8, 0x5FBFB2, 0xC4B29B,
            0x7A6C60, 0xF0857A, 0xBAD27F, 0xF0C06C, 0xAAA9F0, 0xEF97BD, 0x7FD2C6, 0xEAD6BC,
        ]
    )

    public static let noctis = fixture(
        background: 0x052529,
        foreground: 0xB2CACD,
        cursor: 0x40D4E7,
        cursorText: 0x052529,
        selection: (0x0A464D, 0xC1D4D7),
        ansi: [
            0x324A4D, 0xE66533, 0x49E9A6, 0xE4B781, 0x49ACE9, 0xDF769B, 0x49D6E9, 0xB2CACD,
            0x4E6B6E, 0xE97749, 0x60EBB1, 0xE69533, 0x60B6EB, 0xE798B3, 0x60DBEB, 0xC1D4D7,
        ]
    )

    private static func fixture(
        background: UInt32, foreground: UInt32, cursor: UInt32, cursorText: UInt32,
        selection: (background: UInt32, foreground: UInt32), ansi: [UInt32]
    ) -> TerminalPalette {
        guard let palette = TerminalPalette(
            background: .init(hex: background), foreground: .init(hex: foreground),
            cursor: .init(hex: cursor), cursorText: .init(hex: cursorText),
            selectionBackground: .init(hex: selection.background), selectionForeground: .init(hex: selection.foreground),
            ansi: ansi.map(ThemeColor.init(hex:))
        ) else { preconditionFailure("A terminal fixture needs 16 ANSI colors") }
        return palette
    }
}
