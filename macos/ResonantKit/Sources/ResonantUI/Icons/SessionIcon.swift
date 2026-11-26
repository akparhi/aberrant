import ResonantCore
import SwiftUI

/// A tab's kind glyph, sized as in the mock: Claude 16×10, Codex 14×14, the shell 14×14. The view is as wide as its glyph.
public struct SessionIcon: View {
    private let launcher: LauncherID?
    @Environment(\.chromeTheme) private var chrome

    public init(launcher: LauncherID?) {
        self.launcher = launcher
    }

    public var body: some View {
        glyph
            .frame(height: 16)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        switch launcher?.rawValue {
        case "claude":
            // The asset's 24-unit viewBox puts the ink at y 5–20, a third of a point off the pixel grid at 16 pt.
            brand("SessionClaude", ink: ThemeColor(hex: 0xD97757).swiftUIColor, size: 16)
                .offset(y: -1.0 / 3)
        case "codex":
            brand("SessionCodex", ink: LinearGradient(
                colors: [0xB1A7FF, 0x7A9DFF, 0x3941FF].map { ThemeColor(hex: $0).swiftUIColor },
                startPoint: .top, endPoint: .bottom
            ), size: 14)
        default:
            Image(systemName: SymbolAllowlist.terminal)
                .resizable()
                .scaledToFit()
                .frame(width: 13, height: 13)
                .frame(width: 14, height: 14)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
        }
    }

    private func brand<Ink: ShapeStyle>(_ name: String, ink: Ink, size: CGFloat) -> some View {
        Rectangle()
            .fill(ink)
            .frame(width: size, height: size)
            .mask(Image(name, bundle: .module).resizable())
    }
}
