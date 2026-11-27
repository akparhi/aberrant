import Foundation
import AberrantCore
import Testing

struct ConfigLoaderTests {
    @Test func loadsProjectsFromJSON5WithCommentsAndTrailingCommas() throws {
        try withDirectory(projects: """
        {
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
            #expect(config == AberrantConfig(launchers: [Launcher(id: LauncherID(rawValue: "claude"), name: "Claude", run: "claude {claude.flags}"), WorkspaceFixtures.codex], themes: ThemeCatalog.defaults))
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

    @Test func settingsInAberrantJSONAreNoLongerRead() throws {
        try withDirectory(projects: "{launchers: [{name: 'Old', run: 'old'}], externalEditor: 'vim', themes: []}") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config == AberrantConfig(launchers: [Launcher(id: LauncherID(rawValue: "claude"), name: "Claude", run: "claude {claude.flags}"), WorkspaceFixtures.codex], themes: ThemeCatalog.defaults))
        }
    }
    @Test func readsEveryAberrantKeyBesideGhosttyKeys() throws {
        try withDirectory(settings: """
        font-size = 15
        aberrant-launcher = name:"Example Launcher",run:"echo ready"
        aberrant-launcher = name:Direct,run:"echo again",mode:exec
        aberrant-theme = ghostty:Noctis,claude:dark
        aberrant-shortcut = newTab=cmd+t
        aberrant-external-editor = code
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
    @Test func readsLinesTheWayTheCoreDoes() throws {
        try withDirectory(settings: "\u{FEFF}# aberrant-external-editor = commented\r\n\r\n"
            + "  aberrant-shortcut  =  showFiles=shift+super+y  \r\n"
            + "aberrant-external-editor = \"code --wait\"\r\n"
            + "\t# aberrant-shortcut = showChanges=ignored\r\n") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.shortcuts == ["showFiles": "shift+super+y"])
            #expect(config.externalEditor == "code --wait")
        }
    }

    @Test func structValuesKeepQuotedCommasAndDecodeEscapes() throws {
        try withDirectory(settings: #"""
        aberrant-launcher = name:"Echo, twice",run:"printf \"%s\\n\" a,b\tc" , computer-use:false
        aberrant-theme = ghostty:"Gruvbox Dark, Hard",claude:gruvbox
        """#) { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers == [Launcher(
                id: LauncherID(rawValue: "echo-twice"), name: "Echo, twice", run: "printf \"%s\\n\" a,b\tc", computerUse: false
            )])
            #expect(config.themes == [ThemePair(ghostty: "Gruvbox Dark, Hard", claude: "gruvbox")])
        }
    }

    @Test func withoutLauncherLinesClaudeAndCodexAreTheDefaults() throws {
        try withDirectory(settings: "aberrant-external-editor = code\n") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers.map(\.id.rawValue) == ["claude", "codex"])
            #expect(config.launchers.map(\.run) == ["claude {claude.flags}", "codex {codex.flags}"])
            #expect(AberrantCommand.all(in: config).contains(.launch(LauncherID(rawValue: "codex"))))
        }
    }

    @Test func anEmptyLauncherLineClearsTheDefaults() throws {
        try withDirectory(settings: "aberrant-launcher =\n") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers.isEmpty)
        }
    }

    @Test func explicitLauncherLinesReplaceTheDefaults() throws {
        try withDirectory(settings: "aberrant-launcher = name:Mine,run:mine\n") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers.map(\.name) == ["Mine"])
        }
    }

    @Test func anEmptyValueResetsARepeatableKey() throws {
        try withDirectory(settings: """
        aberrant-launcher = name:Dropped,run:dropped
        aberrant-shortcut = showFiles=shift+super+y
        aberrant-external-editor = code
        aberrant-launcher =
        aberrant-shortcut =
        aberrant-external-editor =
        aberrant-launcher = name:Kept,run:kept
        aberrant-shortcut = showChanges=
        """) { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.launchers.map(\.name) == ["Kept"])
            #expect(config.shortcuts == ["showChanges": ""])
            #expect(config.externalEditor == nil)
        }
    }

    @Test func anEmptyThemeValueLeavesNoThemes() throws {
        try withDirectory(settings: "aberrant-theme =\n") { directory in
            let config = try ConfigLoader.load(from: directory)
            #expect(config.themes.isEmpty)
        }
    }

    @Test(arguments: [
        ("aberrant-launcher = name:Typo,run:typo\naberrant-lancher = name:Typo,run:typo", 2, "aberrant-lancher"),
        ("\n\naberrant-launcher = name:NoRun", 3, "aberrant-launcher"),
        ("aberrant-launcher = name:Bad,run:bad,mode:fork", 1, "aberrant-launcher"),
        ("aberrant-theme = ghostty:\"Unclosed,claude:x", 1, "aberrant-theme"),
        ("aberrant-shortcut = showFiles", 1, "aberrant-shortcut"),
        ("aberrant-external-editor", 1, "aberrant-external-editor"),
    ])
    func rejectsABadAberrantLineByLineAndKey(_ source: String, line: Int, key: String) throws {
        try withDirectory(settings: source) { directory in
            let error = try #require(throws: ConfigLoader.SettingsError.self) { try ConfigLoader.load(from: directory) }
            #expect(error.line == line)
            #expect(error.key == key)
        }
    }

    @Test func rejectsDuplicateLauncherNames() throws {
        try withDirectory(settings: "aberrant-launcher = name:Example,run:one\naberrant-launcher = name:Example,run:two") { directory in
            #expect(throws: ConfigLoader.ValidationError.duplicateLauncherName("Example")) {
                try ConfigLoader.load(from: directory)
            }
        }
    }
    private let shortcuts = ["showFiles": "shift+super+e", "selectProject.1": "super+1"]

    @Test func firstLaunchWritesACommentedTemplateThatLoadsAsTheDefaults() throws {
        try withDirectory { directory in
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            let text = try settingsText(in: directory)
            #expect(text.hasPrefix("# "))
            #expect(text.split(separator: "\n").allSatisfy { $0.hasPrefix("#") })
            #expect(text.contains("config-file = ?~/.config/ghostty/config"))
            let config = try ConfigLoader.load(from: directory)
            #expect(config == AberrantConfig(launchers: [Launcher(id: LauncherID(rawValue: "claude"), name: "Claude", run: "claude {claude.flags}"), WorkspaceFixtures.codex], themes: ThemeCatalog.defaults))
        }
    }

    @Test func uncommentingTheTemplateGivesTheDefaultsItDocuments() throws {
        try withDirectory { directory in
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            let file = directory.appendingPathComponent(ConfigLoader.settingsFileName)
            let uncommented = try settingsText(in: directory).replacingOccurrences(of: "# aberrant-", with: "aberrant-")
            try Data(uncommented.utf8).write(to: file)
            let config = try ConfigLoader.load(from: directory)
            #expect(config.themes == ThemeCatalog.defaults)
            #expect(config.shortcuts == shortcuts)
            #expect(config.launchers.map(\.run) == ["claude {claude.flags}", "codex {codex.flags}"])
        }
    }

    @Test func firstLaunchMovesSettingsOutOfAberrantJSONAndKeepsProjects() throws {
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
            try Data("aberrant-external-editor = vim\n".utf8).write(to: file)
            try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            #expect(try settingsText(in: directory) == "aberrant-external-editor = vim\n")
        }
    }

    @Test func anUnreadableAberrantJSONCreatesNothing() throws {
        try withDirectory(projects: "{launchers: [") { directory in
            #expect(throws: (any Error).self) {
                try ConfigLoader.createSettingsFileIfMissing(in: directory, defaultShortcuts: shortcuts)
            }
            let file = directory.appendingPathComponent(ConfigLoader.settingsFileName)
            #expect(!FileManager.default.fileExists(atPath: file.path))
        }
    }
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
