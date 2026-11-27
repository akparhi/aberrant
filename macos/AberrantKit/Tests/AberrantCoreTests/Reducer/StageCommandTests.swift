import Foundation
import AberrantCore
import Testing

@Suite("Reducer.Staging") struct Reducer_StagingTests {
    private let change = GitChange(path: RepoPath(rawValue: "Sources/Workspace.swift"), kind: .modified)

    @Test(arguments: [true, false])
    func stagingAProjectsChangesAsksTheAppToRunGit(_ staged: Bool) {
        var state = WorkspaceFixtures.emptyProject
        let before = state
        let project = WorkspaceFixtures.docs.id

        let effects = reduce(&state, .setStaged(project, [change], staged: staged))

        #expect(effects == [.setStaged(project, [change], staged: staged)])
        #expect(state == before)
    }

    @Test func unknownProjectOrNoChangesDoNothing() {
        var state = WorkspaceFixtures.emptyProject
        #expect(reduce(&state, .setStaged(WorkspaceFixtures.aberrant.id, [change], staged: true)).isEmpty)
        #expect(reduce(&state, .setStaged(WorkspaceFixtures.docs.id, [], staged: true)).isEmpty)
    }
}
