import Foundation
import AberrantCore
import Testing

@Suite("Reducer.Panel") struct Reducer_PanelTests {
    private let project = WorkspaceFixtures.aberrant.id
    private let path = RepoPath(rawValue: "Sources/Workspace.swift")

    @Test func stateSavedWithTheTodosModeStillDecodes() throws {
        let json = #"{"isOpen":true,"upper":"changes","lower":"todos","split":0.5,"width":330}"#
        let panel = try JSONDecoder().decode(PanelState.self, from: Data(json.utf8))
        #expect(panel == PanelState(isOpen: true, upper: .changes, split: 0.5, width: 330))
    }

    @Test func stateSavedWithCollapsedAreasStillDecodes() throws {
        let json = #"{"isOpen":true,"upper":"changes","collapsed":["lower"],"split":0.5,"width":330}"#
        let panel = try JSONDecoder().decode(PanelState.self, from: Data(json.utf8))
        #expect(panel == PanelState(isOpen: true, upper: .changes, split: 0.5, width: 330))
    }

    @Test func selectingATerminalUsesItsOwnPRLinks() throws {
        let linked = try linkedTerminal()
        let unlinked = Tab(id: TabID(rawValue: UUID()), project: project, content: .terminal(TerminalSession()))
        var state = workspace(tabs: [linked, unlinked], selected: linked.id)

        #expect(activeSession(state, project) == linked.id)
        #expect(availableUpperModes(state, project) == [.files, .changes, .pullRequests])

        state.selectedTab[project] = unlinked.id

        #expect(activeSession(state, project) == unlinked.id)
        #expect(availableUpperModes(state, project) == [.files, .changes])
    }

    @Test(arguments: [
        TabContent.file(RepoPath(rawValue: "Sources/Workspace.swift")),
        .diff(RepoPath(rawValue: "Sources/Workspace.swift"), staged: false),
        .pullRequest(WorkspaceFixtures.pullRequest)
    ])
    func documentTabsKeepTheirOriginSession(_ content: TabContent) throws {
        let linked = try linkedTerminal()
        let document = Tab(id: TabID(rawValue: UUID()), project: project, content: content, origin: linked.id)
        let state = workspace(tabs: [linked, document], selected: document.id)

        #expect(activeSession(state, project) == linked.id)
        #expect(availableUpperModes(state, project) == [.files, .changes, .pullRequests])
    }

    @Test func documentsOpenedFromThePanelKeepTheSessionThatWasActive() throws {
        let linked = try linkedTerminal()
        var state = workspace(tabs: [linked], selected: linked.id)

        _ = reduce(&state, .open(project, .diff(path, staged: false), pin: false, origin: nil))
        #expect(activeSession(state, project) == linked.id)

        _ = reduce(&state, .open(project, .file(path), pin: true, origin: nil))
        #expect(activeSession(state, project) == linked.id)
        #expect(availableUpperModes(state, project) == [.files, .changes, .pullRequests])
    }

    @Test func restoredFileWithoutOriginDoesNotUseAnotherTerminal() throws {
        let linked = try linkedTerminal()
        let file = Tab(id: TabID(rawValue: UUID()), project: project, content: .file(path))
        let state = workspace(tabs: [linked, file], selected: file.id)

        #expect(activeSession(state, project) == nil)
        #expect(availableUpperModes(state, project) == [.files, .changes])
    }

    @Test func fileLosesItsSessionWhenTheOriginCloses() throws {
        let origin = try linkedTerminal()
        let remaining = try linkedTerminal()
        let file = Tab(id: TabID(rawValue: UUID()), project: project, content: .file(path), origin: origin.id)
        var state = workspace(tabs: [origin, remaining, file], selected: file.id)
        #expect(activeSession(state, project) == origin.id)

        state.tabs[project] = [remaining, file]

        #expect(activeSession(state, project) == nil)
        #expect(availableUpperModes(state, project) == [.files, .changes])
    }

    @Test func panelSettingsBelongToTheCommandProject() throws {
        let linked = try linkedTerminal()
        let otherProject = WorkspaceFixtures.docs.id
        let otherPanel = PanelState(isOpen: true, upper: .changes)
        let ref = WorkspaceFixtures.pullRequest
        var state = WorkspaceState(
            projects: WorkspaceFixtures.config.projects,
            tabs: [project: [linked]],
            selectedProject: otherProject,
            selectedTab: [project: linked.id],
            panels: [otherProject: otherPanel],
            theme: WorkspaceFixtures.oldestHouse
        )

        _ = reduce(&state, .setPanelOpen(project, true))
        _ = reduce(&state, .setUpperMode(project, .pullRequests))
        let split = WorkspaceCommand.setPanelSplit(project, 0.625)
        let splitEffects = reduce(&state, split)
        #expect(splitEffects == [.persist])
        let repeatedSplitEffects = reduce(&state, split)
        #expect(repeatedSplitEffects.isEmpty)
        _ = reduce(&state, .setPanelWidth(project, 360))
        _ = reduce(&state, .selectPullRequest(project, ref))

        #expect(state.panels[project] == PanelState(
            isOpen: true, upper: .pullRequests, split: 0.625, width: 360,
            selectedPullRequest: ref
        ))
        #expect(state.panels[otherProject] == otherPanel)
    }

    private func linkedTerminal() throws -> Tab {
        let ref = WorkspaceFixtures.pullRequest
        let url = try #require(URL(string: "https://github.com/example/aberrant/pull/1287"))
        let link = PullRequestLink(ref: ref, url: url, source: .agent)
        return Tab(id: TabID(rawValue: UUID()), project: project, content: .terminal(TerminalSession(pullRequests: [link])))
    }

    private func workspace(tabs: [Tab], selected: TabID) -> WorkspaceState {
        WorkspaceState(
            projects: [WorkspaceFixtures.aberrant],
            tabs: [project: tabs],
            selectedProject: project,
            selectedTab: [project: selected],
            theme: WorkspaceFixtures.oldestHouse
        )
    }
}
