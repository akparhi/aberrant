import Foundation
import AberrantCore
import Testing

@Suite struct TabTitle {
    private let project = WorkspaceFixtures.aberrant.id

    private func terminal(_ launcher: LauncherID?, title: String? = nil, override: String? = nil) -> Tab {
        Tab(id: TabID(rawValue: UUID()), project: project,
            content: .terminal(TerminalSession(launcher: launcher, terminalTitle: title)), titleOverride: override)
    }

    @Test func labelPrefersRenameThenLauncherAndTitleThenTitleThenFallback() {
        let claude = WorkspaceFixtures.claude.id
        #expect(terminal(claude, title: "plan", override: "Build logs").displayTitle == "Build logs")
        #expect(terminal(claude, title: "plan").displayTitle == "Claude · plan")
        #expect(terminal(WorkspaceFixtures.codex.id, title: "review").displayTitle == "Codex · review")
        #expect(terminal(LauncherID(rawValue: "fake-claude"), title: "plan").displayTitle == "Fake Claude · plan")
        #expect(terminal(nil, title: "~/Projects/aberrant").displayTitle == "zsh")
        #expect(terminal(claude).displayTitle == "claude")
        #expect(terminal(nil).displayTitle == "zsh")
    }

    @Test(arguments: [
        ("✳ Plan the tab titles", "Plan the tab titles"),
        ("⠂ Plan the tab titles", "Plan the tab titles"),
        ("⠐ Plan ✳ titles", "Plan titles"),
        ("  plan\tthe\ntitles  ", "plan the titles"),
        ("plan\u{1B}titles", "plantitles"),
        ("✳claude", "✳claude"),
        ("⠓⠊ notes", "⠓⠊ notes"),
        ("plan\u{202E}titles", "plantitles"),
    ])
    func cleaningDropsStatusGlyphsAndControls(raw: String, cleaned: String) {
        #expect(TerminalTitle.clean(raw) == cleaned)
    }

    @Test(arguments: ["", "   ", "✳", "⠋ ⠙"])
    func cleaningLeavesNothingFromGlyphsAndBlanks(raw: String) {
        #expect(TerminalTitle.clean(raw) == nil)
    }

    @Test func reducerStoresTheCleanedTitleWithoutPersistingAndKeepsItOverABlank() {
        let tab = terminal(WorkspaceFixtures.claude.id)
        var state = WorkspaceState(projects: [WorkspaceFixtures.aberrant], tabs: [project: [tab]],
                                   theme: ThemePair(ghostty: "Noctis", claude: "Noctis"))

        #expect(reduce(&state, .setTerminalTitle(tab.id, "✳ plan")).isEmpty)
        #expect(state.tabs[project]?.first?.displayTitle == "Claude · plan")

        _ = reduce(&state, .setTerminalTitle(tab.id, "⠂"))
        #expect(state.tabs[project]?.first?.displayTitle == "Claude · plan")
    }

    @Test func aShellTabTypedIntoClaudeReadsAsClaudeUntilTheShellTakesTheTitleBack() {
        let tab = terminal(nil)
        var state = WorkspaceState(projects: [WorkspaceFixtures.aberrant], tabs: [project: [tab]],
                                   theme: ThemePair(ghostty: "Noctis", claude: "Noctis"))
        func session() -> TerminalSession? {
            guard case .terminal(let session) = state.tabs[project]?.first?.content else { return nil }
            return session
        }

        _ = reduce(&state, .setTerminalTitle(tab.id, "⠂ Plan the titles"))
        #expect(state.tabs[project]?.first?.displayTitle == "Claude · Plan the titles")
        #expect(session()?.agentLauncher == WorkspaceFixtures.claude.id)

        _ = reduce(&state, .setTerminalTitle(tab.id, "✳"))
        #expect(state.tabs[project]?.first?.displayTitle == "Claude · Plan the titles")

        _ = reduce(&state, .setTerminalTitle(tab.id, "~/Projects/aberrant"))
        #expect(state.tabs[project]?.first?.displayTitle == "zsh")
        #expect(session()?.agentLauncher == nil)
    }
}
