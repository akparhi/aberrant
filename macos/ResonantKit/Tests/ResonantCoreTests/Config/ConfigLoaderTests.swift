import Foundation
import ResonantCore
import Testing

struct ConfigLoaderTests {
    // MARK: Projects in resonant.json

    @Test func loadsProjectsFromJSON5WithCommentsAndTrailingCommas() throws {
        try withDirectory(projects: """
        {
            // The sidebar manages this list.
            projects: [{name: 'Example Project', cwd: './repo', color: 'Orange', iconOverride: 'icon.svg'},],
        }
        """) { directory in
            let config = try ConfigLoader.load(from: directory)
            let cwd = directory.appendingPathComponent("repo")
            #expect(config.projects == [Project(
                id: ProjectID(rawValue: "example-project"),
                name: "Example Project",
                cwd: cwd,
                color: .named("orange"),
                iconOverride: cwd.appendingPathComponent("icon.svg")
            )])
        }
    }

    @Test func missingFilesUseDefaultsWithoutCreatingThem() throws {
        try withDirectory { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config == ResonantConfig(themes: ThemeCatalog.defaults))
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    @Test func existingMalformedProjectsFileDoesNotUseDefaults() throws {
        try withDirectory(projects: "{projects: [") { directory in
            #expect(throws: DecodingError.self) { try ConfigLoader.load(from: directory) }
        }
    }

    @Test(arguments: ["not-a-color", "#12GG34", "#1234567"])
    func rejectsInvalidProjectColor(_ color: String) throws {
        try withDirectory(projects: "{projects: [{name: 'Example', cwd: '/tmp', color: '\(color)'}]}") { directory in
            #expect(throws: ConfigLoader.ValidationError.invalidProjectColor(project: "Example", color: color)) {
                try ConfigLoader.load(from: directory)
            }
        }
    }

    @Test(arguments: ["Some Repo", "some-repo"])
    func rejectsDuplicateProjectNamesAndSlugCollisions(_ duplicate: String) throws {
        try withDirectory(projects: "{projects: [{name: 'Some Repo', cwd: '/one'}, {name: '\(duplicate)', cwd: '/two'}]}") { directory in
            #expect(throws: ConfigLoader.ValidationError.duplicateProjectName(duplicate)) {
                try ConfigLoader.load(from: directory)
            }
        }
    }

    @Test func expandsHomePathsAndKeepsHexColors() throws {
        try withDirectory(projects: """
        {projects: [{name: 'Example', cwd: '~/my project', color: '#7A9dFF', iconOverride: '~/icon.svg'}]}
        """) { directory in
            let project = try #require(ConfigLoader.load(from: directory).projects.first)
            let home = FileManager.default.homeDirectoryForCurrentUser
            #expect(project.cwd == home.appendingPathComponent("my project"))
            #expect(project.iconOverride == home.appendingPathComponent("icon.svg"))
            #expect(project.color == .hex("#7A9dFF"))
        }
    }

    @Test func settingsInResonantJSONAreNoLongerRead() throws {
        try withDirectory(projects: "{launchers: [{name: 'Old', run: 'old'}], externalEditor: 'vim', themes: []}") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config == ResonantConfig(themes: ThemeCatalog.defaults))
        }
    }

    // MARK: Settings in config

    @Test func readsEveryResonantKeyBesideGhosttyKeys() throws {
        try withDirectory(settings: """
        font-size = 15
        resonant-launcher = name:"Example Launcher",run:"echo ready"
        resonant-launcher = name:Direct,run:"echo again",mode:exec
        resonant-theme = ghostty:Noctis,claude:dark
        resonant-shortcut = newTab=cmd+t
        resonant-external-editor = code
        """) { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers == [
                Launcher(id: LauncherID(rawValue: "example-launcher"), name: "Example Launcher", run: "echo ready"),
                Launcher(id: LauncherID(rawValue: "direct"), name: "Direct", run: "echo again", mode: .exec),
            ])
            #expect(config.themes == [ThemePair(ghostty: "Noctis", claude: "dark")])
            #expect(config.shortcuts == ["newTab": "cmd+t"])
            #expect(config.externalEditor == "code")
        }
    }

    /// Mirrors the core's LineIterator: CR and surrounding blanks trimmed, `#` lines skipped, the key ends at the
    /// first `=`, and one pair of quotes around the whole value comes off.
    @Test func readsLinesTheWayTheCoreDoes() throws {
        try withDirectory(settings: "\u{FEFF}# resonant-external-editor = commented\r\n\r\n"
            + "  resonant-shortcut  =  showFiles=shift+super+y  \r\n"
            + "resonant-external-editor = \"code --wait\"\r\n"
            + "\t# resonant-shortcut = showChanges=ignored\r\n") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.shortcuts == ["showFiles": "shift+super+y"])
            #expect(config.externalEditor == "code --wait")
        }
    }

    @Test func structValuesKeepQuotedCommasAndDecodeEscapes() throws {
        try withDirectory(settings: #"""
        resonant-launcher = name:"Echo, twice",run:"printf \"%s\\n\" a,b\tc" , computer-use:false
        resonant-theme = ghostty:"Gruvbox Dark, Hard",claude:gruvbox
        """#) { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers == [Launcher(
                id: LauncherID(rawValue: "echo-twice"), name: "Echo, twice", run: "printf \"%s\\n\" a,b\tc", computerUse: false
            )])
            #expect(config.themes == [ThemePair(ghostty: "Gruvbox Dark, Hard", claude: "gruvbox")])
        }
    }

    @Test func anEmptyValueResetsARepeatableKey() throws {
        try withDirectory(settings: """
        resonant-launcher = name:Dropped,run:dropped
        resonant-shortcut = showFiles=shift+super+y
        resonant-external-editor = code
        resonant-launcher =
        resonant-shortcut =
        resonant-external-editor =
        resonant-launcher = name:Kept,run:kept
        resonant-shortcut = showChanges=
        """) { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers.map(\.name) == ["Kept"])
            #expect(config.shortcuts == ["showChanges": ""])
            #expect(config.externalEditor == nil)
        }
    }

    @Test func anEmptyThemeValueLeavesNoThemes() throws {
        try withDirectory(settings: "resonant-theme =\n") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.themes.isEmpty)
        }
    }

    @Test(arguments: [
        ("resonant-launcher = name:Typo,run:typo\nresonant-lancher = name:Typo,run:typo", 2, "resonant-lancher"),
        ("\n\nresonant-launcher = name:NoRun", 3, "resonant-launcher"),
        ("resonant-launcher = name:Bad,run:bad,mode:fork", 1, "resonant-launcher"),
        ("resonant-theme = ghostty:\"Unclosed,claude:x", 1, "resonant-theme"),
        ("resonant-shortcut = showFiles", 1, "resonant-shortcut"),
        ("resonant-external-editor", 1, "resonant-external-editor"),
    ])
    func rejectsABadResonantLineByLineAndKey(_ source: String, line: Int, key: String) throws {
        try withDirectory(settings: source) { directory in
            let error = try #require(throws: ConfigLoader.SettingsError.self) { try ConfigLoader.load(from: directory) }
            #expect(error.line == line)
            #expect(error.key == key)
        }
    }

    @Test func rejectsDuplicateLauncherNames() throws {
        try withDirectory(settings: "resonant-launcher = name:Example,run:one\nresonant-launcher = name:Example,run:two") { directory in
            #expect(throws: ConfigLoader.ValidationError.duplicateLauncherName("Example")) {
                try ConfigLoader.load(from: directory)
            }
        }
    }

    // MARK: Core diagnostics

    @Test(arguments: [
        ("/home/config/config:12:resonant-launcher: unknown field", true),
        ("/home/config/config:3:font-size: invalid value", false),
        ("/home/config/included:4:resonant-launcher: unknown field", false),
        ("/home/config/config.bak:4:resonant-launcher: unknown field", false),
        ("cli:1:resonant-launcher: unknown field", false),
        ("resonant-launcher: unknown field", true),
        ("font-size: invalid value", false),
    ])
    func hidesOnlyTheCoresComplaintsAboutResonantKeysInTheSettingsFile(_ message: String, hidden: Bool) {
        #expect(ConfigLoader.isResonantKeyDiagnostic(message, settingsFile: "/home/config/config") == hidden)
    }

    // MARK: First launch and migration

    private let shortcuts = ["showFiles": "shift+super+e", "selectProject.1": "super+1"]

    @Test func firstLaunchWritesACommentedTemplateThatLoadsAsTheDefaults() throws {
        try withDirectory { directory in
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            let text = try settingsText(in: directory)
            #expect(text.hasPrefix("# "))
            #expect(text.split(separator: "\n").allSatisfy { $0.hasPrefix("#") })
            #expect(text.contains("config-file = ?~/.config/ghostty/config"))
            let config = try ConfigLoader.load(from: directory)
            #expect(config == ResonantConfig(themes: ThemeCatalog.defaults))
        }
    }

    @Test func uncommentingTheTemplateGivesTheDefaultsItDocuments() throws {
        try withDirectory { directory in
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            let file = directory.appendingPathComponent(ConfigLoader.settingsFileName)
            let uncommented = try settingsText(in: directory).replacingOccurrences(of: "# resonant-", with: "resonant-")
            try Data(uncommented.utf8).write(to: file)
            let config = try ConfigLoader.load(from: directory)
            #expect(config.themes == ThemeCatalog.defaults)
            #expect(config.shortcuts == shortcuts)
            #expect(config.launchers.map(\.run) == ["claude {claude.flags}"])
        }
    }

    @Test func firstLaunchMovesSettingsOutOfResonantJSONAndKeepsProjects() throws {
        let old = """
        {
            projects: [{name: 'Repo', cwd: '/repo'}],
            launchers: [{name: 'Claude', run: 'claude "{claude.flags}"', mode: 'exec', computerUse: false}, {name: 'Codex', run: 'codex'}],
            themes: [{ghostty: 'Oldest House', claude: 'oldest-house'}],
            shortcuts: {showFiles: 'shift+super+y', showChanges: ''},
            externalEditor: 'zed',
        }
        """
        try withDirectory(projects: old) { directory in
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            let config = try ConfigLoader.load(from: directory)
            #expect(config.projects.map(\.name) == ["Repo"])
            #expect(config.launchers == [
                Launcher(id: LauncherID(rawValue: "claude"), name: "Claude", run: "claude \"{claude.flags}\"", mode: .exec, computerUse: false),
                Launcher(id: LauncherID(rawValue: "codex"), name: "Codex", run: "codex"),
            ])
            #expect(config.themes == [ThemePair(ghostty: "Oldest House", claude: "oldest-house")])
            #expect(config.shortcuts == ["showFiles": "shift+super+y", "showChanges": ""])
            #expect(config.externalEditor == "zed")
            #expect(try String(contentsOf: directory.appendingPathComponent(ConfigLoader.projectsFileName), encoding: .utf8) == old)
        }
    }

    @Test func aSecondRunLeavesTheSettingsFileAlone() throws {
        try withDirectory(projects: "{launchers: [{name: 'Claude', run: 'claude'}]}") { directory in
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            let file = directory.appendingPathComponent(ConfigLoader.settingsFileName)
            try Data("resonant-external-editor = vim\n".utf8).write(to: file)
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            #expect(try settingsText(in: directory) == "resonant-external-editor = vim\n")
        }
    }

    @Test func anUnreadableResonantJSONCreatesNothing() throws {
        try withDirectory(projects: "{launchers: [") { directory in
            #expect(throws: (any Error).self) {
                try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            }
            let file = directory.appendingPathComponent(ConfigLoader.settingsFileName)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }

    // MARK: Helpers

    private func settingsText(in directory: URL) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(ConfigLoader.settingsFileName), encoding: .utf8)
    }

    private func withDirectory(settings: String? = nil, projects: String? = nil, _ body: (URL) throws -> Void) throws {
        let files = FileManager.default
        let directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: files.temporaryDirectory, create: true)
        defer { try? files.removeItem(at: directory) }
        if let settings { try Data(settings.utf8).write(to: directory.appendingPathComponent(ConfigLoader.settingsFileName)) }
        if let projects { try Data(projects.utf8).write(to: directory.appendingPathComponent(ConfigLoader.projectsFileName)) }
        try body(directory)
    }
}
