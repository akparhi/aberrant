import Foundation
import GhosttyKit

/// Resonant's two config files around upstream's loads (seam S2). `defaults.ghostty` loads first, so every user line
/// wins over it. `theme.ghostty` loads last, so the theme resonant applies wins over any `theme` line the user wrote.
/// Stock Ghostty never reads either file, and `RESONANT_DISABLE=1` skips both.
enum ResonantConfigFiles {
    private static let enabled = ProcessInfo.processInfo.environment["RESONANT_DISABLE"] != "1"

    static func loadDefaults(into config: ghostty_config_t) {
        load(Bundle.main.url(forResource: "defaults", withExtension: "ghostty"), into: config)
    }

    static func loadTheme(into config: ghostty_config_t) {
        let file = ResonantPaths().state.appendingPathComponent("theme.ghostty")
        if enabled { FirstLaunchTheme.create(at: file) }
        load(file, into: config)
    }

    private static func load(_ file: URL?, into config: ghostty_config_t) {
        guard enabled, let file, FileManager.default.fileExists(atPath: file.path) else { return }
        ghostty_config_load_file(config, file.path)
    }
}
