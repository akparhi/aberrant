import Foundation
import GhosttyKit
import AberrantCore

/// Aberrant's config files in place of upstream's default loads (seam S2). `defaults.ghostty` loads first, so every
/// user line wins over it. The user's file is aberrant's own `config`, never Ghostty's default paths; the core skips
/// its `aberrant-*` lines and aberrant reads them (`ConfigLoader`). `theme.ghostty` loads last, so the theme aberrant
/// applies wins over any `theme` line the user wrote. `ABERRANT_DISABLE=1` skips all three and restores upstream.
enum AberrantConfigFiles {
    private static let enabled = ProcessInfo.processInfo.environment["ABERRANT_DISABLE"] != "1"
    private static let settingsFile = AberrantPaths().config.appendingPathComponent(ConfigLoader.settingsFileName)

    static func loadDefaults(into config: ghostty_config_t) {
        load(Bundle.main.url(forResource: "defaults", withExtension: "ghostty"), into: config)
    }

    static func loadUser(into config: ghostty_config_t) {
        guard enabled else { return ghostty_config_load_default_files(config) }
        load(settingsFile, into: config)
    }

    static func loadTheme(into config: ghostty_config_t) {
        let file = AberrantPaths().state.appendingPathComponent("theme.ghostty")
        if enabled { FirstLaunchTheme.create(at: file) }
        load(file, into: config)
    }

    /// Hides the core's "unknown field" for the `aberrant-*` keys aberrant itself reads.
    static func isAberrantKeyDiagnostic(_ message: String) -> Bool {
        enabled && ConfigLoader.isAberrantKeyDiagnostic(message, settingsFile: settingsFile.path)
    }

    private static func load(_ file: URL?, into config: ghostty_config_t) {
        guard enabled, let file, FileManager.default.fileExists(atPath: file.path) else { return }
        ghostty_config_load_file(config, file.path)
    }
}
