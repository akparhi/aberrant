import GhosttyKit
import AberrantCore

extension TerminalPalette {
    /// Reads the terminal colors of a finalized Ghostty config.
    ///
    /// The C API cannot read `cursor-color`, `cursor-text` or `selection-*` because they are `TerminalColor` unions
    /// with no C value, and D3 forbids adding one. The palette only feeds chrome and syntax derivation, so those
    /// four take stand-ins that keep the derived chrome readable: ANSI blue as the cursor, which becomes the accent,
    /// and ANSI bright black as the selection, which must stay a dark surface under light text.
    /// yagni: ANSI stand-ins; read the active theme file if the accent must follow the theme's `cursor-color`.
    init?(ghostty config: Ghostty.Config) {
        guard let raw = config.config,
              let background = Self.color(raw, "background"),
              let foreground = Self.color(raw, "foreground") else { return nil }
        var palette = ghostty_config_palette_s()
        let key = "palette"
        guard ghostty_config_get(raw, &palette, key, UInt(key.lengthOfBytes(using: .utf8))) else { return nil }
        let ansi = withUnsafeBytes(of: palette.colors) { bytes in
            bytes.bindMemory(to: ghostty_config_color_s.self).prefix(16).map(ThemeColor.init)
        }
        self.init(
            background: background, foreground: foreground,
            cursor: ansi[4], cursorText: background,
            selectionBackground: ansi[8], selectionForeground: foreground,
            ansi: ansi
        )
    }

    private static func color(_ config: ghostty_config_t, _ key: String) -> ThemeColor? {
        var color = ghostty_config_color_s()
        guard ghostty_config_get(config, &color, key, UInt(key.lengthOfBytes(using: .utf8))) else { return nil }
        return ThemeColor(color)
    }
}

private extension ThemeColor {
    init(_ color: ghostty_config_color_s) {
        self.init(red: color.r, green: color.g, blue: color.b)
    }
}
