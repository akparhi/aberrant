import Foundation
import AberrantCore
import Testing

@Suite struct Reducer {
    @Suite struct Tabs {
        private let project = WorkspaceFixtures.aberrant.id

        @Test func newTabAppendsSelectsAndMaterializes() {
            let existing = terminal()
            let added = terminal()
            var state = workspace([existing], selecting: existing)

            let effects = reduce(&state, .newTab(project, added.content, id: added.id))

            #expect(state.tabs[project] == [existing, added])
            #expect(state.selectedTab[project] == added.id)
            #expect(effects.contains(.materialize(added.id)))
            #expect(effects.contains(.show(added.id)))
            #expect(effects.contains(.persist))
        }

        @Test func choosingReplacesTheChooserInPlaceWithTheSession() {
            let left = terminal()
            let right = terminal()
            let chooser = TabID(rawValue: UUID())
            var state = workspace([left, right], selecting: left)
            _ = reduce(&state, .newTab(project, .chooser, id: chooser))
            _ = reduce(&state, .moveTab(chooser, toIndex: 1))
            let session = TabID(rawValue: UUID())

            let effects = reduce(&state, .choose(chooser, .terminal(TerminalSession()), id: session))

            #expect(state.tabs[project]?.map(\.id) == [left.id, session, right.id])
            #expect(state.selectedTab[project] == session)
            #expect(effects.prefix(2) == [.discard(chooser), .materialize(session)])
            #expect(effects.contains(.show(session)))
        }

        @Test func chooseIgnoresATabThatIsNotAChooser() {
            let tab = terminal()
            var state = workspace([tab], selecting: tab)
            let before = state

            #expect(reduce(&state, .choose(tab.id, .terminal(TerminalSession()), id: TabID(rawValue: UUID()))).isEmpty)
            #expect(state == before)
        }

        @Test func replayingNewTabDoesNotDuplicateOrReselectIt() {
            let existing = terminal()
            let added = terminal()
            var state = workspace([existing, added], selecting: existing)
            let beforeReplay = state

            let effects = reduce(&state, .newTab(project, added.content, id: added.id))

            #expect(state == beforeReplay)
            #expect(effects.isEmpty)
        }

        @Test func selectTabShowsItWithoutChangingTabOrder() {
            let first = terminal()
            let second = terminal()
            var state = workspace([first, second], selecting: first)

            let effects = reduce(&state, .selectTab(second.id))

            #expect(state.selectedTab[project] == second.id)
            #expect(state.tabs[project] == [first, second])
            #expect(effects.contains(.show(second.id)))
        }

        @Test func viewingATerminalClearsItsUnreadActivity() throws {
            let first = terminal()
            let agent = AgentInstance(key: AgentKey(rawValue: "2468:1800000000"), agent: "claude",
                                      activity: Activity(status: .needsInput, unread: true))
            let second = Tab(
                id: TabID(rawValue: UUID()), project: project,
                content: .terminal(TerminalSession(passive: Activity(unread: true), agents: [agent]))
            )
            var state = workspace([first, second], selecting: first)

            _ = reduce(&state, .selectTab(second.id))

            let tab = try #require(state.tabs[project]?.first { $0.id == second.id })
            guard case .terminal(let session) = tab.content else {
                Issue.record("Selecting a terminal should preserve its content kind.")
                return
            }
            #expect(!session.passive.unread)
            let activity = try #require(session.agents.first?.activity)
            #expect(activity == Activity(status: .needsInput))
        }

        @Test func closingSelectedTabShowsTheRemainingTab() {
            let closing = terminal()
            let remaining = terminal()
            var state = workspace([closing, remaining], selecting: closing)

            let effects = reduce(&state, .closeTab(closing.id, discardEdits: false))

            #expect(state.tabs[project] == [remaining])
            #expect(state.selectedTab[project] == remaining.id)
            #expect(effects.contains(.discard(closing.id)))
            #expect(effects.contains(.show(remaining.id)))
        }

        @Test func closingLastTabLeavesTheProjectSelectedWithNoTab() {
            let last = terminal()
            var state = workspace([last], selecting: last)

            let effects = reduce(&state, .closeTab(last.id, discardEdits: false))

            #expect(state.tabs[project, default: []].isEmpty)
            #expect(state.selectedTab[project] == nil)
            #expect(state.selectedProject == project)
            #expect(effects.contains(.discard(last.id)))
        }

        @Test func closingAnEditedFileRequiresPermissionToDiscard() {
            let file = Tab(
                id: TabID(rawValue: UUID()), project: project,
                content: .file(RepoPath(rawValue: "README.md")), hasUnsavedEdits: true
            )
            let remaining = terminal()
            var state = workspace([file, remaining], selecting: file)
            let beforeClose = state

            let blocked = reduce(&state, .closeTab(file.id, discardEdits: false))

            #expect(blocked == [.confirmDiscardEdits(file.id)])
            #expect(state == beforeClose)

            let confirmed = reduce(&state, .closeTab(file.id, discardEdits: true))

            #expect(state.tabs[project] == [remaining])
            #expect(confirmed.contains(.discard(file.id)))
        }

        @Test func closeOtherTabsKeepsTheAnchorAndLeavesOtherProjectsAlone() {
            let left = terminal()
            let anchor = terminal()
            let right = terminal()
            let docs = WorkspaceFixtures.docs.id
            let otherProjectTab = terminal(in: docs)
            var state = workspace([left, anchor, right], selecting: right)
            state.tabs[docs] = [otherProjectTab]
            state.selectedTab[docs] = otherProjectTab.id

            let effects = reduce(&state, .closeOtherTabs(anchor.id))

            #expect(state.tabs[project] == [anchor])
            #expect(state.selectedTab[project] == anchor.id)
            #expect(state.tabs[docs] == [otherProjectTab])
            #expect(state.selectedTab[docs] == otherProjectTab.id)
            #expect(effects.contains(.discard(left.id)))
            #expect(effects.contains(.discard(right.id)))
            #expect(!effects.contains(.discard(anchor.id)))
            #expect(!effects.contains(.discard(otherProjectTab.id)))
        }

        @Test func closeTabsToRightKeepsTheAnchorAndTabsToItsLeft() {
            let left = terminal()
            let anchor = terminal()
            let right = terminal()
            var state = workspace([left, anchor, right], selecting: left)

            let effects = reduce(&state, .closeTabsToRight(anchor.id))

            #expect(state.tabs[project] == [left, anchor])
            #expect(state.selectedTab[project] == left.id)
            #expect(effects.contains(.discard(right.id)))
            #expect(!effects.contains(.discard(left.id)))
            #expect(!effects.contains(.discard(anchor.id)))
        }

        @Test func bulkCloseKeepsAllTabsUntilEditedFilesAreConfirmed() {
            let anchor = terminal()
            let clean = terminal()
            let edited = Tab(
                id: TabID(rawValue: UUID()), project: project,
                content: .file(RepoPath(rawValue: "README.md")), hasUnsavedEdits: true
            )
            var state = workspace([anchor, clean, edited], selecting: anchor)
            let beforeClose = state

            let effects = reduce(&state, .closeTabsToRight(anchor.id))

            #expect(effects == [.confirmDiscardEdits(edited.id)])
            #expect(state == beforeClose)
        }

        @Test func moveTabUsesItsFinalIndexAndPreservesSelectionByID() {
            let first = terminal()
            let second = terminal()
            let third = terminal()
            var state = workspace([first, second, third], selecting: first)

            _ = reduce(&state, .moveTab(first.id, toIndex: 2))

            #expect(state.tabs[project] == [second, third, first])
            #expect(state.selectedTab[project] == first.id)
        }

        @Test func renameTabSetsAndClearsTheTitleOverride() {
            let tab = terminal()
            var state = workspace([tab], selecting: tab)

            _ = reduce(&state, .renameTab(tab.id, "Build logs"))
            #expect(state.tabs[project]?.first?.titleOverride == "Build logs")

            _ = reduce(&state, .renameTab(tab.id, nil))
            #expect(state.tabs[project] == [tab])
        }

        private func terminal(in project: ProjectID = WorkspaceFixtures.aberrant.id) -> Tab {
            Tab(id: TabID(rawValue: UUID()), project: project, content: .terminal(TerminalSession()))
        }

        private func workspace(_ tabs: [Tab], selecting selection: Tab) -> WorkspaceState {
            WorkspaceState(
                projects: WorkspaceFixtures.config.projects, tabs: [project: tabs], selectedProject: project,
                selectedTab: [project: selection.id], theme: WorkspaceFixtures.oldestHouse
            )
        }
    }
}
