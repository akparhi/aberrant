import ResonantCore
import SwiftUI

/// Where the active theme sits in the cycle: the HUD's "8 / 8" counter and its "Next:" line.
public struct ThemeCyclePosition: Equatable {
    public let index: Int
    public let count: Int
    public let next: ThemePair

    /// Nil when `current` is not in `themes`, so the HUD shows no counter rather than a wrong one.
    public init?(current: ThemePair, themes: [ThemePair]) {
        guard let index = themes.firstIndex(of: current) else { return nil }
        self.index = index
        count = themes.count
        next = themes[(index + 1) % themes.count]
    }

    public var counter: String { "\(index + 1) / \(count)" }
}

/// The overlay that names the theme for a moment after a cycle (mock c4F9HF, node BsbNu).
public struct ThemeHUDView: View {
    public static let width: CGFloat = 420
    /// How long the HUD stays after the last theme change before it fades.
    public static let duration: UInt64 = 1_500_000_000

    /// The gap between the HUD and the trailing edge of a content column `width` wide.
    /// c4F9HF centres the HUD on its 1180 pt terminal component, drawn when the sidebar was 260 pt, so the HUD keeps
    /// that terminal's 380 pt trailing gap; narrower content pulls it left until it meets the leading edge.
    public static func trailingInset(in width: CGFloat) -> CGFloat {
        min((1180 - Self.width) / 2, max(0, width - Self.width))
    }

    private let current: ThemePair
    private let themes: [ThemePair]
    @Environment(\.chromeTheme) private var chrome

    public init(current: ThemePair, themes: [ThemePair]) {
        self.current = current
        self.themes = themes
    }

    public var body: some View {
        let position = ThemeCyclePosition(current: current, themes: themes)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: SymbolAllowlist.palette)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 13.7, height: 13.1) // ChromeIcon's 12 x 11.5 palette ink, scaled from 14 to 16 pt
                    .frame(width: 16, height: 16)
                    .foregroundStyle(chrome.accent.swiftUIColor)
                    .accessibilityHidden(true)
                Text(current.ghostty)
                    .textStyle(.hudTitle)
                    .foregroundStyle(chrome.strongForeground.swiftUIColor)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let position {
                    Text(position.counter)
                        .textStyle(.body)
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                }
            }
            HStack(spacing: 6) {
                ForEach(themes, id: \.ghostty) { theme in
                    swatch(theme)
                }
            }
            if let position {
                Text("Next: \(position.next.ghostty)")
                    .textStyle(.secondary)
                    .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(width: Self.width)
        .background {
            // Shadow the card only: on the whole stack it also shadows every glyph and dims the gallery render.
            RoundedRectangle(cornerRadius: 12)
                .fill(chrome.raised.swiftUIColor)
                .shadow(color: .black.opacity(0.6), radius: 20, y: 16)
        }
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.border.swiftUIColor, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.themeHUD)
    }

    private func swatch(_ theme: ThemePair) -> some View {
        let colors = ThemeSwatch(theme, current: current, chrome: chrome)
        let selected = theme == current
        let ring = selected ? 2.0 : 1.0
        return RoundedRectangle(cornerRadius: 2)
            .fill(colors.accent.swiftUIColor)
            .frame(height: 4)
            .padding([.horizontal, .bottom], 5)
            .frame(maxWidth: .infinity, minHeight: 30, maxHeight: 30, alignment: .bottom)
            .background(colors.background.swiftUIColor, in: RoundedRectangle(cornerRadius: 6))
            .accessibilityElement()
            .accessibilityLabel(theme.ghostty)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            .overlay(
                RoundedRectangle(cornerRadius: 6 + ring)
                    .strokeBorder((selected ? chrome.strongForeground : ThemeSwatch.ring).swiftUIColor, lineWidth: ring)
                    .padding(-ring)
                    .accessibilityHidden(true)
            )
    }
}

/// A theme's background and accent, as the HUD's swatch row draws them.
struct ThemeSwatch {
    static let ring = ThemeColor(hex: 0xFFFFFF, alpha: 0x1F)

    let background: ThemeColor
    let accent: ThemeColor

    /// The bundled themes take the mock's colours, which are hand-picked rather than derived from each palette.
    /// yagni: a theme outside the catalog shows the live chrome when active and a neutral chip otherwise;
    /// read each theme file's palette if users start adding their own themes to the cycle.
    init(_ theme: ThemePair, current: ThemePair, chrome: ChromeTheme) {
        if let designed = Self.designed[theme.ghostty] {
            (background, accent) = designed
        } else if theme == current {
            (background, accent) = (chrome.background, chrome.accent)
        } else {
            (background, accent) = (chrome.surface, chrome.faintForeground)
        }
    }

    private static let designed: [String: (ThemeColor, ThemeColor)] = [
        "Oldest House": (.init(hex: 0x1E1A17), .init(hex: 0xE8823F)),
        "Gruvbox Dark": (.init(hex: 0x282828), .init(hex: 0xFE8019)),
        "Gruvbox Dark Hard": (.init(hex: 0x1D2021), .init(hex: 0xFABD2F)),
        "Gruvbox Material Dark Hard": (.init(hex: 0x202020), .init(hex: 0xE78A4E)),
        "One Dark Modern Pro": (.init(hex: 0x1E2227), .init(hex: 0x61AFEF)),
        "Horizon": (.init(hex: 0x1C1E26), .init(hex: 0xE95678)),
        "Sweet Dracula Monokai": (.init(hex: 0x211F2D), .init(hex: 0xFF79C6)),
        "Noctis": (.init(hex: 0x052529), .init(hex: 0x40D4E7)),
    ]
}
