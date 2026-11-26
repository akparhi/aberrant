import Foundation
import GhosttyKit
import ResonantCore

/// Resonant's config files in place of upstream's default loads (seam S2). `defaults.ghostty` loads first, so every
/// user line wins over it. The user's file is resonant's own `config`, never Ghostty's default paths; the core skips
/// its `resonant-*` lines and resonant reads them (`ConfigLoader`). `theme.ghostty` loads last, so the theme resonant
/// applies wins over any `theme` line the user wrote. `RESONANT_DISABLE=1` skips all three and restores upstream.
enum ResonantConfigFiles {
    private static let enabled = ProcessInfo.processInfo.environment["RESONANT_DISABLE"] != "1"
    private static let settingsFile = ResonantPaths().config.appendingPathComponent(ConfigLoader.settingsFileName)

    static func loadDefaults(into config: ghostty_config_t) {
        load(Bundle.main.url(forResource: "defaults", withExtension: "ghostty"), into: config)
    }

    static func loadUser(into config: ghostty_config_t) {
        guard enabled else { return ghostty_config_load_default_files(config) }
        load(settingsFile, into: config)
    }

    static func loadTheme(into config: ghostty_config_t) {
        let file = ResonantPaths().state.appendingPathComponent("theme.ghostty")
        if enabled { FirstLaunchTheme.create(at: file) }
        load(file, into: config)
    }

    /// Hides the core's "unknown field" for the `resonant-*` keys resonant itself reads.
    static func isResonantKeyDiagnostic(_ message: String) -> Bool {
        enabled && ConfigLoader.isResonantKeyDiagnostic(message, settingsFile: settingsFile.path)
    }

    private static func load(_ file: URL?, into config: ghostty_config_t) {
        guard enabled, let file, FileManager.default.fileExists(atPath: file.path) else { return }
        ghostty_config_load_file(config, file.path)
    }
}
