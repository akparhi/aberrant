import ResonantCore

extension ProjectColor {
    /// The colour to draw, or nil for a hex value the config loader would have rejected.
    var themeColor: ThemeColor? {
        switch self {
        case .named(let name):
            Self.palette[name]
        case .hex(let value):
            value.wholeMatch(of: /#[0-9a-fA-F]{6}/) == nil ? nil : UInt32(value.dropFirst(), radix: 16).map(ThemeColor.init(hex:))
        }
    }

    private static let palette: [String: ThemeColor] = [
        "amber": ThemeColor(hex: 0xF5A524),
        "aqua": ThemeColor(hex: 0x2EC4C4),
        "blue": ThemeColor(hex: 0x3B82F6),
        "brown": ThemeColor(hex: 0x9A6B43),
        "charcoal": ThemeColor(hex: 0x6B7280),
        "crimson": ThemeColor(hex: 0xDC143C),
        "green": ThemeColor(hex: 0xA8C266),
        "indigo": ThemeColor(hex: 0x5B5BD6),
        "magenta": ThemeColor(hex: 0xD946EF),
        "navy": ThemeColor(hex: 0x5B7FC9),
        "olive": ThemeColor(hex: 0x8A9433),
        "orange": ThemeColor(hex: 0xF97316),
        "purple": ThemeColor(hex: 0xC08AE0),
        "red": ThemeColor(hex: 0xEF4444),
        "rose": ThemeColor(hex: 0xF43F5E),
        "teal": ThemeColor(hex: 0x14B8A6),
    ]
}
