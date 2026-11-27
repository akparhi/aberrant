/// The mocked themes return their design tokens exactly. Any other palette derives chrome with at least 4.5:1
/// contrast for text on every chrome surface, except `faintForeground`, which the design keeps at 3:1.
public func deriveChrome(from palette: TerminalPalette) -> ChromeTheme {
    if let designed = designedChrome.first(where: { $0.palette.sharesHues(with: palette) }) {
        return designed.chrome
    }
    let background = palette.background
    let black = ThemeColor(hex: 0x000000)
    let white = ThemeColor(hex: 0xFFFFFF)
    let dark = ColorMath.contrastRatio(white, background) >= ColorMath.contrastRatio(black, background)
    let readableInk = dark ? white : black

    let surface = blend(background, toward: dark ? black : white, amount: 0.20)
    func lifted(_ amount: Double) -> ThemeColor {
        ensuringContrast(blend(background, toward: readableInk, amount: amount), with: [readableInk], toward: background)
    }
    let hover = lifted(0.02)
    let raised = lifted(0.05)
    let selection = ensuringContrast(
        blend(background, toward: palette.selectionBackground, amount: 0.55),
        with: [readableInk], toward: background
    )
    let surfaces = [background, surface, hover, raised, selection]

    func text(_ color: ThemeColor, minimum: Double = 4.5) -> ThemeColor {
        ensuringContrast(color, with: surfaces, toward: readableInk, minimum: minimum)
    }
    let foreground = text(palette.foreground)

    return ChromeTheme(
        background: background,
        surface: surface,
        hover: hover,
        raised: raised,
        selection: selection,
        textSelection: palette.selectionBackground,
        border: blend(background, toward: foreground, amount: 0.085),
        foreground: foreground,
        strongForeground: text(blend(foreground, toward: readableInk, amount: 0.5)),
        mutedForeground: text(blend(foreground, toward: background, amount: 0.27)),
        faintForeground: text(blend(foreground, toward: background, amount: 0.5), minimum: 3),
        accent: text(palette.cursor),
        attention: text(palette[ansi: 3] ?? palette.foreground),
        success: text(palette[ansi: 2] ?? palette.foreground),
        danger: text(palette[ansi: 1] ?? palette.foreground),
        merged: text(palette[ansi: 5] ?? palette.foreground),
        untracked: text(palette[ansi: 4] ?? palette.foreground),
        wash: translucent(readableInk, alpha: 0x0D),
        avatarPlaceholder: .avatarPurple,
        diffAddedBackground: translucent(palette[ansi: 2] ?? palette.foreground, alpha: 0x1F),
        diffRemovedBackground: translucent(palette[ansi: 1] ?? palette.foreground, alpha: 0x24)
    )
}

private let designedChrome: [(palette: TerminalPalette, chrome: ChromeTheme)] = [
    (.oldestHouse, .oldestHouse), (.noctis, .noctis),
]

private extension TerminalPalette {
    /// Ghostty cannot report cursor or selection colors and user copies of a theme retune bright ANSI, so a palette
    /// is recognised by background, foreground and the eight normal ANSI colors.
    func sharesHues(with other: TerminalPalette) -> Bool {
        background == other.background && foreground == other.foreground
            && (0..<8).allSatisfy { self[ansi: $0] == other[ansi: $0] }
    }
}

private func translucent(_ color: ThemeColor, alpha: UInt8) -> ThemeColor {
    ThemeColor(red: color.red, green: color.green, blue: color.blue, alpha: alpha)
}

private func ensuringContrast(
    _ color: ThemeColor, with backgrounds: [ThemeColor], toward fallback: ThemeColor, minimum: Double = 4.5
) -> ThemeColor {
    func isReadable(_ candidate: ThemeColor) -> Bool {
        backgrounds.allSatisfy { ColorMath.contrastRatio(candidate, $0) >= minimum }
    }
    guard !isReadable(color) else { return color }

    var low = 0.0
    var high = 1.0
    var readable = fallback
    for _ in 0..<8 {
        let midpoint = (low + high) / 2
        let candidate = blend(color, toward: fallback, amount: midpoint)
        if isReadable(candidate) {
            high = midpoint
            readable = candidate
        } else {
            low = midpoint
        }
    }
    return readable
}

private func blend(_ color: ThemeColor, toward target: ThemeColor, amount: Double) -> ThemeColor {
    func channel(_ start: UInt8, _ end: UInt8) -> UInt8 {
        UInt8((Double(start) + (Double(end) - Double(start)) * amount).rounded())
    }
    return ThemeColor(red: channel(color.red, target.red), green: channel(color.green, target.green), blue: channel(color.blue, target.blue))
}
