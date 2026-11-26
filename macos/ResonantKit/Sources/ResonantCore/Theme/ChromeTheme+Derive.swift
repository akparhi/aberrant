/// Derives chrome colors with at least 4.5:1 contrast for text on every chrome surface.
public func deriveChrome(from palette: TerminalPalette) -> ChromeTheme {
    let background = palette.background
    let black = ThemeColor(hex: 0x000000)
    let white = ThemeColor(hex: 0xFFFFFF)
    let dark = ColorMath.contrastRatio(white, background) >= ColorMath.contrastRatio(black, background)
    let readableInk = dark ? white : black

    let surface = blend(background, toward: dark ? black : white, amount: 0.20)
    let raised = ensuringContrast(blend(background, toward: readableInk, amount: 0.05), with: [readableInk], toward: background)
    let selection = ensuringContrast(
        blend(background, toward: palette.selectionBackground, amount: 0.55),
        with: [readableInk], toward: background
    )
    let surfaces = [background, surface, raised, selection]

    func text(_ color: ThemeColor) -> ThemeColor {
        ensuringContrast(color, with: surfaces, toward: readableInk)
    }

    return ChromeTheme(
        background: background,
        surface: surface,
        raised: raised,
        selection: selection,
        border: blend(background, toward: readableInk, amount: 0.15),
        foreground: text(palette.foreground),
        mutedForeground: text(blend(palette.foreground, toward: background, amount: 0.25)),
        accent: text(palette.cursor),
        attention: text(palette[ansi: 3] ?? palette.foreground),
        success: text(palette[ansi: 2] ?? palette.foreground),
        danger: text(palette[ansi: 1] ?? palette.foreground),
        merged: text(palette[ansi: 5] ?? palette.foreground)
    )
}

private func ensuringContrast(_ color: ThemeColor, with backgrounds: [ThemeColor], toward fallback: ThemeColor) -> ThemeColor {
    func isReadable(_ candidate: ThemeColor) -> Bool {
        backgrounds.allSatisfy { ColorMath.contrastRatio(candidate, $0) >= 4.5 }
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
