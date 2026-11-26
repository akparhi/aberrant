/// Chrome colors. The mocked themes carry the design file's variables verbatim; the pen variable each token
/// mirrors is named in its comment.
public struct ChromeTheme: Equatable, Sendable {
    /// `bg`: window, terminal and active tab.
    public let background: ThemeColor
    /// `sidebar`: sidebar, tab row and panel.
    public let surface: ThemeColor
    /// `hover`: hovered rows and tabs.
    public let hover: ThemeColor
    /// `raised`: buttons and popovers above a surface.
    public let raised: ThemeColor
    /// `selrow`: the selected row.
    public let selection: ThemeColor
    /// `selection`: selected text.
    public let textSelection: ThemeColor
    /// `line`: dividers and outlines.
    public let border: ThemeColor
    /// `fg`: body text.
    public let foreground: ThemeColor
    /// `fg-strong`: selected and active labels, headings.
    public let strongForeground: ThemeColor
    /// `fg-2`: secondary text.
    public let mutedForeground: ThemeColor
    /// `fg-3`: section labels, inactive icons, separators. Below 4.5:1 by design.
    public let faintForeground: ThemeColor
    /// `accent`.
    public let accent: ThemeColor
    /// `yellow`.
    public let attention: ThemeColor
    /// `green`.
    public let success: ThemeColor
    /// `red`.
    public let danger: ThemeColor
    /// `magenta`: merged pull requests.
    public let merged: ThemeColor
    /// `blue`: untracked files.
    public let untracked: ThemeColor
    /// `chip-bg`: translucent fill for count and link badges and inline code.
    public let wash: ThemeColor
    /// Author circle in PR headers and comments while avatars are not loaded. The mock's purple in every theme.
    public let avatarPlaceholder: ThemeColor
    /// `diff-add-bg`: translucent.
    public let diffAddedBackground: ThemeColor
    /// `diff-del-bg`: translucent.
    public let diffRemovedBackground: ThemeColor

    public init(
        background: ThemeColor, surface: ThemeColor, hover: ThemeColor, raised: ThemeColor, selection: ThemeColor,
        textSelection: ThemeColor, border: ThemeColor, foreground: ThemeColor, strongForeground: ThemeColor,
        mutedForeground: ThemeColor, faintForeground: ThemeColor, accent: ThemeColor, attention: ThemeColor,
        success: ThemeColor, danger: ThemeColor, merged: ThemeColor, untracked: ThemeColor, wash: ThemeColor,
        avatarPlaceholder: ThemeColor, diffAddedBackground: ThemeColor, diffRemovedBackground: ThemeColor
    ) {
        self.background = background
        self.surface = surface
        self.hover = hover
        self.raised = raised
        self.selection = selection
        self.textSelection = textSelection
        self.border = border
        self.foreground = foreground
        self.strongForeground = strongForeground
        self.mutedForeground = mutedForeground
        self.faintForeground = faintForeground
        self.accent = accent
        self.attention = attention
        self.success = success
        self.danger = danger
        self.merged = merged
        self.untracked = untracked
        self.wash = wash
        self.avatarPlaceholder = avatarPlaceholder
        self.diffAddedBackground = diffAddedBackground
        self.diffRemovedBackground = diffRemovedBackground
    }

    public static let oldestHouse = ChromeTheme(
        background: .init(hex: 0x1E1A17), surface: .init(hex: 0x171411), hover: .init(hex: 0x221D19),
        raised: .init(hex: 0x28221E), selection: .init(hex: 0x2E2621), textSelection: .init(hex: 0x45382F),
        border: .init(hex: 0x2E2823), foreground: .init(hex: 0xD6C1A6), strongForeground: .init(hex: 0xEFE2CF),
        mutedForeground: .init(hex: 0xA39282), faintForeground: .init(hex: 0x7A6C60), accent: .init(hex: 0xE8823F),
        attention: .init(hex: 0xE6A748), success: .init(hex: 0xA8C266), danger: .init(hex: 0xE86A5C),
        merged: .init(hex: 0xE47AA8), untracked: .init(hex: 0x9291E6), wash: .init(hex: 0xFFFFFF, alpha: 0x0D),
        avatarPlaceholder: .avatarPurple,
        diffAddedBackground: .init(hex: 0xA8C266, alpha: 0x1F), diffRemovedBackground: .init(hex: 0xE86A5C, alpha: 0x24)
    )

    public static let noctis = ChromeTheme(
        background: .init(hex: 0x052529), surface: .init(hex: 0x031B1E), hover: .init(hex: 0x0A3136),
        raised: .init(hex: 0x0B3035), selection: .init(hex: 0x0E3D43), textSelection: .init(hex: 0x0F4A50),
        border: .init(hex: 0x0D3A3F), foreground: .init(hex: 0xB2CACD), strongForeground: .init(hex: 0xE4F1F2),
        mutedForeground: .init(hex: 0x87A7AB), faintForeground: .init(hex: 0x5B858B), accent: .init(hex: 0x40D4E7),
        attention: .init(hex: 0xFFC180), success: .init(hex: 0x49E9A6), danger: .init(hex: 0xE66533),
        merged: .init(hex: 0xDF769B), untracked: .init(hex: 0x49ACE9), wash: .init(hex: 0xFFFFFF, alpha: 0x0D),
        avatarPlaceholder: .avatarPurple,
        diffAddedBackground: .init(hex: 0x49E9A6, alpha: 0x21), diffRemovedBackground: .init(hex: 0xE66533, alpha: 0x26)
    )
}

extension ThemeColor {
    static let avatarPurple = ThemeColor(hex: 0xC08AE0)
}
