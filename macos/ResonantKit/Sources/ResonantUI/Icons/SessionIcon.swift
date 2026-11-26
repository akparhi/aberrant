import AppKit
import ResonantCore
import SwiftUI

public struct SessionIcon: View {
    private static let hasTerminalSymbol = NSImage(
        systemSymbolName: SymbolAllowlist.terminal, accessibilityDescription: nil
    ) != nil

    private let launcher: LauncherID?
    @Environment(\.chromeTheme) private var chrome

    public init(launcher: LauncherID?) {
        self.launcher = launcher
    }

    public var body: some View {
        glyph
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        switch launcher?.rawValue {
        case "claude":
            brand("SessionClaude", ink: ThemeColor(hex: 0xD97757).swiftUIColor, size: 16)
        case "codex":
            brand("SessionCodex", ink: LinearGradient(
                colors: [0xB1A7FF, 0x7A9DFF, 0x3941FF].map { ThemeColor(hex: $0).swiftUIColor },
                startPoint: .top, endPoint: .bottom
            ), size: 14)
        default:
            terminalGlyph.foregroundStyle(chrome.mutedForeground.swiftUIColor)
        }
    }

    @ViewBuilder private var terminalGlyph: some View {
        if Self.hasTerminalSymbol {
            Image(systemName: SymbolAllowlist.terminal)
                .font(.system(size: 13))
                .symbolRenderingMode(.monochrome)
        } else {
            Image("SessionTerminal", bundle: .module)
                .renderingMode(.template)
                .resizable()
                .frame(width: 13, height: 13)
        }
    }

    private func brand<Ink: ShapeStyle>(_ name: String, ink: Ink, size: CGFloat) -> some View {
        Rectangle()
            .fill(ink)
            .frame(width: size, height: size)
            .mask(Image(name, bundle: .module).resizable())
    }
}
