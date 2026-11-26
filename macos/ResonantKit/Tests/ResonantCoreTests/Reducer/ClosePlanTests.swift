import Foundation
import ResonantCore
import Testing

@Suite struct ClosePlanTests {
    private let editor = TabID(rawValue: UUID())
    private let terminal = TabID(rawValue: UUID())
    private let resonant = WorkspaceFixtures.resonant
    private let docs = WorkspaceFixtures.docs

    @Test func quitAsksAboutAnUnsavedDocumentWithoutAnyLiveProcess() {
        let plan = closePlan(workspace(dirty: true), closing: .quit, facts: LiveFacts())

        #expect(plan.decision == .confirm)
        #expect(plan.groups.map(\.project) == [resonant.id])
        #expect(plan.groups.flatMap(\.tabs).map(\.id) == [editor])
        #expect(plan.groups.flatMap(\.tabs).map(\.reasons) == [[.unsavedEdits]])
    }

    @Test(arguments: [CloseScope.window, .quit])
    func workspaceCloseIncludesHiddenProcessesInTheirOwnProject(scope: CloseScope) {
        let plan = closePlan(workspace(dirty: true), closing: scope, facts: LiveFacts(liveProcessTabs: [terminal]))

        #expect(plan.decision == .confirm)
        #expect(plan.groups.map(\.project) == [resonant.id, docs.id])
        #expect(plan.groups.map { $0.tabs.map(\.id) } == [[editor], [terminal]])
        #expect(plan.groups.map { $0.tabs.map(\.reasons) } == [[[.unsavedEdits]], [[.liveProcess]]])
    }

    @Test func tabScopesOnlyConsiderTabsBeingClosed() {
        let state = workspace(dirty: false)
        let facts = LiveFacts(liveProcessTabs: [terminal])

        let one = closePlan(state, closing: .tab(editor), facts: facts)
        #expect(one.decision == .close)
        #expect(one.groups.isEmpty)

        let several = closePlan(state, closing: .tabs([editor, terminal]), facts: facts)
        #expect(several.decision == .confirm)
        #expect(several.groups.map(\.project) == [docs.id])
        #expect(several.groups.flatMap(\.tabs).map(\.id) == [terminal])
    }

    @Test func quitWaitsForAPendingSaveEvenWhenTheEditorLooksClean() {
        let state = workspace(dirty: false)
        let pending = LiveFacts(pendingSaveTabs: [editor])
        let waiting = closePlan(state, closing: .quit, facts: pending)

        #expect(waiting.decision == .waitForSaves)
        #expect(waiting.groups.flatMap(\.tabs).map(\.id) == [editor])
        #expect(waiting.groups.flatMap(\.tabs).map(\.reasons) == [[.pendingSave]])
        #expect(closePlan(state, closing: .tab(terminal), facts: pending).decision == .close)
        #expect(closePlan(state, closing: .quit, facts: LiveFacts()).decision == .close)
    }

    @Test func aPendingSaveTakesPrecedenceOverConfirmation() {
        let state = workspace(dirty: true)
        let waiting = closePlan(state, closing: .tab(editor), facts: LiveFacts(pendingSaveTabs: [editor]))

        #expect(waiting.decision == .waitForSaves)
        #expect(waiting.groups.flatMap(\.tabs).map(\.reasons) == [[.unsavedEdits, .pendingSave]])
        #expect(closePlan(state, closing: .tab(editor), facts: LiveFacts()).decision == .confirm)
    }

    private func workspace(dirty: Bool) -> WorkspaceState {
        WorkspaceState(
            projects: [resonant, docs],
            tabs: [
                resonant.id: [Tab(
                    id: editor, project: resonant.id, content: .file(RepoPath(rawValue: "Sources/Workspace.swift")),
                    hasUnsavedEdits: dirty
                )],
                docs.id: [Tab(id: terminal, project: docs.id, content: .terminal(TerminalSession()))]
            ],
            selectedProject: resonant.id,
            selectedTab: [resonant.id: editor, docs.id: terminal],
            theme: WorkspaceFixtures.oldestHouse
        )
    }
}
