import AberrantCore
import SwiftUI

/// A tab's kind glyph, sized as in the mock: Claude 16×10, Codex and the shell `squareSize` (14 in tabs, 16 in the
/// empty project's options). The view is as wide as its glyph.
public struct SessionIcon: View {
    private let launcher: LauncherID?
    private let squareSize: CGFloat
    @Environment(\.chromeTheme) private var chrome

    public init(launcher: LauncherID?, squareSize: CGFloat = 14) {
        self.launcher = launcher
        self.squareSize = squareSize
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
            ), size: squareSize)
        default:
            brand("SessionShell", ink: chrome.mutedForeground.swiftUIColor, size: squareSize)
        }
    }

    private func brand<Ink: ShapeStyle>(_ name: String, ink: Ink, size: CGFloat) -> some View {
        Rectangle()
            .fill(ink)
            .frame(width: size, height: size)
            .mask(Image(name, bundle: .module).resizable())
    }
}
