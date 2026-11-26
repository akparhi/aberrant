import Foundation
import os
import ResonantCore

/// Runs the reducer's `applyTheme` effect (D12). It is the only writer of `theme.ghostty`.
///
/// Applying writes `theme.ghostty`, reloads the app-level Ghostty config so seam S2 loads it last and
/// `ThemeObserver` republishes the chrome, then points Claude Code's theme at the matching aberrant preset.
/// Claude's settings are rewritten on every apply, so a failed write heals on the next one.
@MainActor
final class ThemeSwitcher {
    private static let logger = Logger(subsystem: "resonant", category: "theme")
    private let ghostty: Ghostty.App
    private let files: ThemeFiles

    init(
        ghostty: Ghostty.App,
        paths: ResonantPaths = ResonantPaths(),
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) {
        self.ghostty = ghostty
        files = ThemeFiles(
            ghosttyURL: paths.state.appendingPathComponent("theme.ghostty"),
            claudeSettingsURL: Self.claudeSettings(environment)
        )
    }

    /// The pair whose Ghostty theme `theme.ghostty` names, so a relaunch keeps cycling from where it was.
    func active(among themes: [ThemePair]) -> ThemePair? {
        guard let name = try? files.readGhostty() else { return nil }
        return themes.first { $0.ghostty == name }
    }

    func apply(_ theme: ThemePair) {
        do {
            try files.writeGhostty(theme)
        } catch {
            Self.logger.error("Could not write theme.ghostty: \(error.localizedDescription, privacy: .public)")
            return
        }
        ghostty.reloadConfig()
        do {
            try files.writeClaude(theme)
        } catch {
            Self.logger.info("Claude theme not updated: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// An isolated instance (`RESONANT_HOME`) must never touch the user's real Claude settings.
    private static func claudeSettings(_ environment: [String: String]) -> URL {
        if let home = environment["RESONANT_HOME"], home.hasPrefix("/") {
            return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("claude/settings.json")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }
}
