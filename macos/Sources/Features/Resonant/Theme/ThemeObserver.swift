import Combine
import Foundation
import ResonantCore

/// The colors every chrome view draws from, derived from the terminal palette.
struct ThemeTokens: Equatable {
    let palette: TerminalPalette
    let chrome: ChromeTheme
    let syntax: SyntaxTheme

    init(palette: TerminalPalette) {
        self.palette = palette
        chrome = deriveChrome(from: palette)
        syntax = deriveSyntax(from: palette)
    }
}

/// Follows the app-level Ghostty config and republishes the theme tokens whenever it reloads.
@MainActor
final class ThemeObserver: ObservableObject {
    @Published private(set) var tokens: ThemeTokens
    private var observation: NSObjectProtocol?

    init(_ config: Ghostty.Config) {
        tokens = ThemeTokens(palette: TerminalPalette(ghostty: config) ?? .oldestHouse)
        // A nil object selects the app-level reload; surface-level changes carry their surface view.
        observation = NotificationCenter.default.addObserver(
            forName: .ghosttyConfigDidChange, object: nil, queue: .main
        ) { [weak self] notification in
            guard notification.object == nil,
                  let config = notification.userInfo?[Notification.Name.GhosttyConfigChangeKey] as? Ghostty.Config,
                  let palette = TerminalPalette(ghostty: config) else { return }
            MainActor.assumeIsolated {
                guard let self, self.tokens.palette != palette else { return }
                self.tokens = ThemeTokens(palette: palette)
            }
        }
    }

    deinit {
        if let observation { NotificationCenter.default.removeObserver(observation) }
    }
}
