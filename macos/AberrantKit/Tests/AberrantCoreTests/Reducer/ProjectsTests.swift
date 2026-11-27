import Foundation
import AberrantCore
import Testing

@Suite("Reducer.Projects") struct Reducer_ProjectsTests {
    @Test func selectingProjectShowsItsPreviouslySelectedTab() throws {
        var state = WorkspaceFixtures.populated
        let project = WorkspaceFixtures.aberrant.id
        let tab = try #require(state.selectedTab[project])
        state.selectedProject = WorkspaceFixtures.docs.id

        let effects = reduce(&state, .selectProject(project))

        #expect(state.selectedProject == project)
        #expect(state.selectedTab[project] == tab)
        #expect(effects.contains(.show(tab)))
        #expect(effects.contains(.persist))
    }

    @Test func selectingProjectWithNoTabsHidesThePreviousTab() throws {
        var state = WorkspaceFixtures.populated
        let empty = WorkspaceFixtures.docs.id
        state.tabs[empty] = []
        state.selectedTab[empty] = nil
        state.selectedProject = WorkspaceFixtures.aberrant.id
        let previous = try #require(state.selectedTab[WorkspaceFixtures.aberrant.id])

        let effects = reduce(&state, .selectProject(empty))

        #expect(state.selectedProject == empty)
        #expect(effects == [.hide(previous), .persist])
    }

    @Test func configReloadSelectsRemainingProjectAndPreservesItsWorkspace() throws {
        let before = WorkspaceFixtures.populated
        let removed = WorkspaceFixtures.docs.id
        var state = before
        state.selectedProject = removed
        let removedTab = TabID(rawValue: UUID())
        state.tabs[removed] = [Tab(id: removedTab, project: removed, content: .terminal(TerminalSession()))]
        state.selectedTab[removed] = removedTab
        state.panels[removed] = PanelState(isOpen: true)
        var config = WorkspaceFixtures.config
        var remaining = WorkspaceFixtures.aberrant
        remaining.color = .hex("#336699")
        config.projects = [remaining]

        let effects = reduce(&state, .configReloaded(config))

        #expect(state.projects == [remaining])
        #expect(state.selectedProject == remaining.id)
        #expect(state.tabs[remaining.id] == before.tabs[remaining.id])
        #expect(state.selectedTab[remaining.id] == before.selectedTab[remaining.id])
        #expect(state.panels[remaining.id] == before.panels[remaining.id])
        #expect(state.tabs[removed] == nil)
        #expect(state.selectedTab[removed] == nil)
        #expect(state.panels[removed] == nil)
        let selectedTab = try #require(before.selectedTab[remaining.id])
        #expect(effects == [.discard(removedTab), .show(selectedTab), .persist])
    }

    @Test func togglingSidebarCollapsesAndReopensIt() {
        var state = WorkspaceFixtures.empty

        _ = reduce(&state, .toggleSidebar)
        #expect(state.sidebarCollapsed)

        _ = reduce(&state, .toggleSidebar)
        #expect(!state.sidebarCollapsed)
    }

    @Test func settingThemeUpdatesWorkspaceAndRequestsHostApplication() {
        var state = WorkspaceFixtures.populated
        let theme = WorkspaceFixtures.noctis

        let effects = reduce(&state, .setTheme(theme))

        #expect(state.theme == theme)
        #expect(effects.contains(.applyTheme(theme)))
    }

    @Test func cyclingThemeUsesConfiguredOrderAndWraps() {
        var state = WorkspaceFixtures.empty
        let first = WorkspaceFixtures.oldestHouse
        let next = ThemePair(ghostty: "Night Shift", claude: "Night Shift")
        _ = reduce(&state, .configReloaded(AberrantConfig(themes: [first, next])))

        let forward = reduce(&state, .cycleTheme)
        #expect(state.theme == next)
        #expect(forward.contains(.applyTheme(next)))

        let wrapped = reduce(&state, .cycleTheme)
        #expect(state.theme == first)
        #expect(wrapped.contains(.applyTheme(first)))
    }

    @Test func removingProjectWithNoTabsDropsItAndForgetsItsFolder() {
        var state = WorkspaceFixtures.populated
        let docs = WorkspaceFixtures.docs
        state.tabs[docs.id] = []
        state.selectedTab[docs.id] = nil
        state.selectedProject = WorkspaceFixtures.aberrant.id

        let effects = reduce(&state, .removeProject(docs.id))

        #expect(!state.projects.contains { $0.id == docs.id })
        #expect(effects == [.forgetProject(docs.cwd), .persist])
    }

    @Test func removingProjectWithTabsIsRefused() throws {
        var state = WorkspaceFixtures.populated
        let project = WorkspaceFixtures.aberrant.id
        try #require(!state.tabs[project, default: []].isEmpty)
        let before = state

        let effects = reduce(&state, .removeProject(project))

        #expect(effects.isEmpty)
        #expect(state == before)
    }
}
