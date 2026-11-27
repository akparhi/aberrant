import Foundation
import AberrantCore
import Testing

struct ThemeFilesTests {
    @Test func eightCyclesUpdateBothFilesAndPreserveSettingsLayout() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ghostty = directory.appendingPathComponent("state/theme.ghostty")
        let settings = directory.appendingPathComponent("settings.json")
        let profile = directory.appendingPathComponent("profile.json")
        try FileManager.default.createSymbolicLink(at: settings, withDestinationURL: profile)
        let fixture = #"""
        {
          "hooks": { "theme": "nested" },
          "label": "literal \"theme\": \"🐚\"",
          "theme" : THEME_VALUE,
          "enabled": true
        }
        """# + "\n"
        let initial = fixture.replacingOccurrences(of: "THEME_VALUE", with: #""custom:aberrant:oldest-house""#)
        try Data(initial.utf8).write(to: profile)
        let files = ThemeFiles(ghosttyURL: ghostty, claudeSettingsURL: settings)
        #expect(try files.readGhostty() == nil)
        var state = WorkspaceState(
            theme: .init(ghostty: "Oldest House", claude: "oldest-house"), themes: ThemeCatalog.defaults
        )
        let expected = [
            ("Gruvbox Dark", "gruvbox-dark-medium"),
            ("Gruvbox Dark Hard", "gruvbox-dark-hard"),
            ("Gruvbox Material Dark Hard", "gruvbox-material-dark-hard"),
            ("One Dark Modern Pro", "one-dark-modern-pro"),
            ("Horizon", "horizon"),
            ("Sweet Dracula Monokai", "sweet-dracula-monokai"),
            ("Noctis", "noctis"),
            ("Oldest House", "oldest-house"),
        ]
        for (name, slug) in expected {
            let effects = reduce(&state, .cycleTheme)
            try #require(effects == [.applyTheme(.init(ghostty: name, claude: slug))])
            try files.writeGhostty(state.theme)
            try files.writeClaude(state.theme)
            #expect(try String(contentsOf: ghostty, encoding: .utf8) == "theme = \(name)\n")
            #expect(try files.readGhostty() == name)
            let updated = fixture.replacingOccurrences(of: "THEME_VALUE", with: "\"custom:aberrant:\(slug)\"")
            #expect(try String(contentsOf: profile, encoding: .utf8) == updated)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: settings.path) == profile.path)
        }
    }

    @Test func retryRepairsClaudeSettingsWithoutChangingGhosttyTimestamp() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let ghostty = directory.appendingPathComponent("theme.ghostty")
        let settings = directory.appendingPathComponent("settings.json")
        let files = ThemeFiles(ghosttyURL: ghostty, claudeSettingsURL: settings)
        let theme = ThemePair(ghostty: "Noctis", claude: "noctis")
        try files.writeGhostty(theme)
        let timestamp = Date(timeIntervalSince1970: 1_000)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: ghostty.path)
        #expect(throws: CocoaError.self) { try files.writeClaude(theme) }

        try Data(#"{"theme":"dark"}"#.utf8).write(to: settings)
        try files.writeGhostty(theme)
        try files.writeClaude(theme)
        let attributes = try FileManager.default.attributesOfItem(atPath: ghostty.path)
        #expect(attributes[.modificationDate] as? Date == timestamp)
        #expect(try String(contentsOf: settings, encoding: .utf8) == #"{"theme":"custom:aberrant:noctis"}"#)
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory
    }
}
