public struct ChromeTheme: Equatable, Sendable {
    public let background: ThemeColor
    public let surface: ThemeColor
    public let raised: ThemeColor
    public let selection: ThemeColor
    public let border: ThemeColor
    public let foreground: ThemeColor
    public let mutedForeground: ThemeColor
    public let accent: ThemeColor
    public let attention: ThemeColor
    public let success: ThemeColor
    public let danger: ThemeColor
    public let merged: ThemeColor

    public init(
        background: ThemeColor, surface: ThemeColor, raised: ThemeColor, selection: ThemeColor, border: ThemeColor,
        foreground: ThemeColor, mutedForeground: ThemeColor, accent: ThemeColor, attention: ThemeColor,
        success: ThemeColor, danger: ThemeColor, merged: ThemeColor
    ) {
        self.background = background
        self.surface = surface
        self.raised = raised
        self.selection = selection
        self.border = border
        self.foreground = foreground
        self.mutedForeground = mutedForeground
        self.accent = accent
        self.attention = attention
        self.success = success
        self.danger = danger
        self.merged = merged
    }

    public static let oldestHouse = ChromeTheme(
        background: .init(hex: 0x1E1A17), surface: .init(hex: 0x171411), raised: .init(hex: 0x28221E),
        selection: .init(hex: 0x2E2620), border: .init(hex: 0x382F28), foreground: .init(hex: 0xEAD6BC),
        mutedForeground: .init(hex: 0xAE9C8C), accent: .init(hex: 0xE8823F), attention: .init(hex: 0xE6A748),
        success: .init(hex: 0xA8C266), danger: .init(hex: 0xE86A5C), merged: .init(hex: 0xC08AE0)
    )

    public static let noctis = ChromeTheme(
        background: .init(hex: 0x052529), surface: .init(hex: 0x031B1E), raised: .init(hex: 0x0B2E33),
        selection: .init(hex: 0x0E3C43), border: .init(hex: 0x133D43), foreground: .init(hex: 0xD8EBED),
        mutedForeground: .init(hex: 0x8EADB1), accent: .init(hex: 0x40D4E7), attention: .init(hex: 0xE4B781),
        success: .init(hex: 0x49E9A6), danger: .init(hex: 0xE97749), merged: .init(hex: 0xC08AE0)
    )
}
