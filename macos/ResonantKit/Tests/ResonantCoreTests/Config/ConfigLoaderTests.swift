import Foundation
import ResonantCore
import Testing

struct ConfigLoaderTests {
    @Test func loadsJSON5WithCommentsAndTrailingCommas() throws {
        try withConfig("""
        {
            // Launch commands stay in the user's shell by default.
            projects: [{name: 'Example Project', cwd: './repo', color: 'Orange', iconOverride: 'icon.svg'}],
            launchers: [
                {name: 'Example Launcher', run: 'echo ready'},
                {name: 'Direct', run: 'echo again', mode: 'exec'},
            ],
            themes: [{ghostty: 'Noctis', claude: 'dark'}],
            shortcuts: { 'newTab': 'cmd+t' },
            externalEditor: 'code',
        }
        """) { url in
            let config = try ConfigLoader.load(from: url)
            let cwd = url.deletingLastPathComponent().appendingPathComponent("repo")
            #expect(config.projects == [Project(
                id: ProjectID(rawValue: "example-project"),
                name: "Example Project",
                cwd: cwd,
                color: .named("orange"),
                iconOverride: cwd.appendingPathComponent("icon.svg")
            )])
            #expect(config.launchers == [
                Launcher(id: LauncherID(rawValue: "example-launcher"), name: "Example Launcher", run: "echo ready"),
                Launcher(id: LauncherID(rawValue: "direct"), name: "Direct", run: "echo again", mode: .exec),
            ])
            #expect(config.themes == [ThemePair(ghostty: "Noctis", claude: "dark")])
            #expect(config.shortcuts == ["newTab": "cmd+t"])
            #expect(config.externalEditor == "code")
        }
    }

    @Test func missingFileUsesDefaultsWithoutCreatingIt() throws {
        try withConfig(nil) { url in
            let config = try ConfigLoader.load(from: url)
            #expect(config == ResonantConfig(themes: ThemeCatalog.defaults))
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func missingThemesKeyCyclesTheCatalog() throws {
        try withConfig("{projects: []}") { url in
            let config = try ConfigLoader.load(from: url)
            #expect(config.themes == ThemeCatalog.defaults)
        }
    }

    @Test func emptyThemesListStaysEmpty() throws {
        try withConfig("{themes: []}") { url in
            let config = try ConfigLoader.load(from: url)
            #expect(config.themes.isEmpty)
        }
    }

    @Test func existingMalformedFileDoesNotUseDefaults() throws {
        try withConfig("{projects: [") { url in
            #expect(throws: DecodingError.self) { try ConfigLoader.load(from: url) }
        }
    }

    @Test(arguments: ["not-a-color", "#12GG34", "#1234567"])
    func rejectsInvalidProjectColor(_ color: String) throws {
        try withConfig("{projects: [{name: 'Example', cwd: '/tmp', color: '\(color)'}]}") { url in
            #expect(throws: ConfigLoader.ValidationError.invalidProjectColor(project: "Example", color: color)) {
                try ConfigLoader.load(from: url)
            }
        }
    }

    @Test(arguments: ["Some Repo", "some-repo"])
    func rejectsDuplicateProjectNamesAndSlugCollisions(_ duplicate: String) throws {
        try withConfig("{projects: [{name: 'Some Repo', cwd: '/one'}, {name: '\(duplicate)', cwd: '/two'}]}") { url in
            #expect(throws: ConfigLoader.ValidationError.duplicateProjectName(duplicate)) {
                try ConfigLoader.load(from: url)
            }
        }
    }

    @Test func rejectsDuplicateLauncherNames() throws {
        try withConfig("{launchers: [{name: 'Example', run: 'one'}, {name: 'Example', run: 'two'}]}") { url in
            #expect(throws: ConfigLoader.ValidationError.duplicateLauncherName("Example")) {
                try ConfigLoader.load(from: url)
            }
        }
    }

    @Test func expandsHomePathsAndKeepsHexColors() throws {
        try withConfig("""
        {projects: [{name: 'Example', cwd: '~/my project', color: '#7A9dFF', iconOverride: '~/icon.svg'}]}
        """) { url in
            let project = try #require(ConfigLoader.load(from: url).projects.first)
            let home = FileManager.default.homeDirectoryForCurrentUser
            #expect(project.cwd == home.appendingPathComponent("my project"))
            #expect(project.iconOverride == home.appendingPathComponent("icon.svg"))
            #expect(project.color == .hex("#7A9dFF"))
        }
    }

    private func withConfig(_ source: String?, _ body: (URL) throws -> Void) throws {
        let files = FileManager.default
        let directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: files.temporaryDirectory, create: true)
        defer { try? files.removeItem(at: directory) }
        let url = directory.appendingPathComponent("resonant.json")
        if let source { try Data(source.utf8).write(to: url) }
        try body(url)
    }
}
