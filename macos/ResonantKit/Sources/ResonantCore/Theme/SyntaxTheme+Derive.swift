/// Derives token colors from the palette's ANSI hues, each with at least 4.5:1 contrast on the background.
public func deriveSyntax(from palette: TerminalPalette) -> SyntaxTheme {
    let background = palette.background
    let black = ThemeColor(hex: 0x000000)
    let white = ThemeColor(hex: 0xFFFFFF)
    let readableInk = ColorMath.contrastRatio(white, background) >= ColorMath.contrastRatio(black, background) ? white : black

    func token(_ color: ThemeColor?) -> ThemeColor {
        readable(color ?? palette.foreground, on: background, toward: readableInk)
    }
    func muted(_ amount: Double) -> ThemeColor {
        token(mix(palette.foreground, toward: background, amount: amount))
    }

    let foreground = token(palette.foreground)
    return SyntaxTheme(background: background, foreground: foreground, colors: [
        .plain: foreground,
        .keyword: token(palette[ansi: 5]),
        .string: token(palette[ansi: 2]),
        .number: token(palette[ansi: 3]),
        .comment: muted(0.4),
        .type: token(palette[ansi: 6]),
        .function: token(palette[ansi: 4]),
        .variable: foreground,
        .constant: token(palette[ansi: 1]),
        .operatorSymbol: muted(0.15),
        .punctuation: muted(0.25),
    ])
}

private func readable(_ color: ThemeColor, on background: ThemeColor, toward ink: ThemeColor) -> ThemeColor {
    guard ColorMath.contrastRatio(color, background) < 4.5 else { return color }
    var low = 0.0
    var high = 1.0
    var result = ink
    for _ in 0..<8 {
        let midpoint = (low + high) / 2
        let candidate = mix(color, toward: ink, amount: midpoint)
        if ColorMath.contrastRatio(candidate, background) >= 4.5 {
            high = midpoint
            result = candidate
        } else {
            low = midpoint
        }
    }
    return result
}

private func mix(_ color: ThemeColor, toward target: ThemeColor, amount: Double) -> ThemeColor {
    func channel(_ start: UInt8, _ end: UInt8) -> UInt8 {
        UInt8((Double(start) + (Double(end) - Double(start)) * amount).rounded())
    }
    return ThemeColor(red: channel(color.red, target.red), green: channel(color.green, target.green), blue: channel(color.blue, target.blue))
}
