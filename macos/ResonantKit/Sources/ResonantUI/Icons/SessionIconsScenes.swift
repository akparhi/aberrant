import ResonantCore
import SwiftUI

extension GalleryScene {
    static let sessionIconsScenes: [GalleryScene] = [
        GalleryScene("session-icons", size: CGSize(width: 432, height: 256)) { _ in
            VStack(spacing: 0) {
                ForEach(ThemeCatalog.defaults, id: \.ghostty) { pair in
                    let chrome = sessionIconChrome(for: pair.ghostty)
                    HStack(spacing: 16) {
                        Text(pair.ghostty)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Label { Text("Claude") } icon: { SessionIcon(launcher: WorkspaceFixtures.claude.id) }
                        Label { Text("Codex") } icon: { SessionIcon(launcher: WorkspaceFixtures.codex.id) }
                        Label { Text("zsh") } icon: { SessionIcon(launcher: nil) }
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 16)
                    .frame(height: 32)
                    .foregroundStyle(chrome.foreground.swiftUIColor)
                    .background(chrome.background.swiftUIColor)
                    .environment(\.chromeTheme, chrome)
                }
            }
        },
        // Each glyph centred in a 24 pt cell on the tab background, for pixel comparison against the mock's tab kinds.
        GalleryScene("session-icons-strip", size: CGSize(width: 120, height: 24)) { theme in
            HStack(spacing: 0) {
                Group {
                    SessionIcon(launcher: WorkspaceFixtures.claude.id)
                    SessionIcon(launcher: WorkspaceFixtures.codex.id)
                    SessionIcon(launcher: nil)
                    ChromeIcon(.file)
                    ChromeIcon(.theme)
                }
                .frame(width: 24, height: 24)
            }
            .frame(width: 120, height: 24, alignment: .leading)
            .background(theme.chrome.background.swiftUIColor)
            .environment(\.chromeTheme, theme.chrome)
        },
    ]
}

private func sessionIconChrome(for name: String) -> ChromeTheme {
    if name == "Oldest House" { return deriveChrome(from: .oldestHouse) }
    if name == "Noctis" { return deriveChrome(from: .noctis) }

    // Only the terminal background, foreground and selection affect the shell icon and its backdrop.
    let (background, foreground, selection): (UInt32, UInt32, UInt32) = switch name {
    case "Gruvbox Dark": (0x282828, 0xEBDBB2, 0x665C54)
    case "Gruvbox Dark Hard": (0x1D2021, 0xEBDBB2, 0x665C54)
    case "Gruvbox Material Dark Hard": (0x202020, 0xDDC7A1, 0x504945)
    case "One Dark Modern Pro": (0x1E2227, 0xCCCCCC, 0x2D4961)
    case "Horizon": (0x1C1E26, 0xD5D8DA, 0x6C6F93)
    case "Sweet Dracula Monokai": (0x211F2D, 0xD4D4D4, 0x333B55)
    default: preconditionFailure("Missing session icon gallery palette: \(name)")
    }
    let paper = ThemeColor(hex: background)
    let ink = ThemeColor(hex: foreground)
    guard let palette = TerminalPalette(
        background: paper, foreground: ink, cursor: ink, cursorText: paper,
        selectionBackground: .init(hex: selection), selectionForeground: ink,
        ansi: Array(repeating: ink, count: 16)
    ) else { preconditionFailure("A terminal palette needs 16 ANSI colors") }
    return deriveChrome(from: palette)
}
