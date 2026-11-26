import Foundation
import ResonantCore
import Testing

@Suite("Reducer.PullRequests") struct Reducer_PullRequestsTests {
    private let project = WorkspaceFixtures.resonant.id

    @Test func repeatedLinksAreNoOps() throws {
        let tab = terminal()
        var state = workspace([tab])
        let link = try link(1, .manual)
        let command = WorkspaceCommand.linkPullRequest(tab.id, link)

        #expect(reduce(&state, command) == [.persist])
        #expect(reduce(&state, command).isEmpty)
        #expect(try session(state).pullRequests == [link])
    }

    @Test(arguments: [LinkSource.manual, .agent, .created])
    func explicitLinksSurviveBranchRefresh(_ source: LinkSource) throws {
        let branch = try link(1, .branch)
        let explicit = try link(1, source)
        let tab = terminal([branch])
        var state = workspace([tab])

        #expect(reduce(&state, .linkPullRequest(tab.id, explicit)) == [.persist])
        #expect(reduce(&state, .linkPullRequest(tab.id, branch)).isEmpty)
        #expect(reduce(&state, .syncBranchLinks(tab.id, [branch])).isEmpty)
        #expect(reduce(&state, .syncBranchLinks(tab.id, [])).isEmpty)
        #expect(try session(state).pullRequests == [explicit])
    }

    @Test(arguments: [LinkSource.manual, .agent, .created])
    func aUserDismissalBlocksBranchLinksUntilExplicitlyRelinked(_ source: LinkSource) throws {
        let branch = try link(1, .branch)
        let tab = terminal([branch])
        var state = workspace([tab])
        let dismiss = WorkspaceCommand.unlinkPullRequest(tab.id, branch.ref, byUser: true)

        #expect(reduce(&state, dismiss) == [.persist])
        #expect(reduce(&state, dismiss).isEmpty)
        #expect(reduce(&state, .syncBranchLinks(tab.id, [branch])).isEmpty)
        #expect(reduce(&state, .linkPullRequest(tab.id, branch)).isEmpty)
        #expect(try session(state).pullRequests.isEmpty)
        #expect(try session(state).dismissedPullRequests == [branch.ref])

        let explicit = try link(1, source)
        #expect(reduce(&state, .linkPullRequest(tab.id, explicit)) == [.persist])
        #expect(try session(state).pullRequests == [explicit])
        #expect(try session(state).dismissedPullRequests.isEmpty)

        #expect(reduce(&state, .unlinkPullRequest(tab.id, explicit.ref, byUser: false)) == [.persist])
        #expect(reduce(&state, .syncBranchLinks(tab.id, [branch])) == [.persist])
        #expect(try session(state).pullRequests == [branch])
    }

    @Test func branchSyncReplacesOnlyBranchLinksInTheTargetSession() throws {
        let old = try link(1, .branch)
        let fresh = try link(2, .branch)
        let manual = try link(3, .manual)
        let overlap = try link(3, .branch)
        let tab = terminal([old, manual])
        let other = terminal([old])
        var state = workspace([tab, other])
        let refresh = WorkspaceCommand.syncBranchLinks(tab.id, [fresh, overlap, fresh])

        #expect(reduce(&state, refresh) == [.persist])
        #expect(reduce(&state, refresh).isEmpty)
        #expect(Set(try session(state).pullRequests.map(\.ref)) == [manual.ref, fresh.ref])
        #expect(try session(state).pullRequests.count == 2)
        #expect(try session(state).pullRequests.contains(manual))
        #expect(state.tabs[project]?.last == other)
    }

    @Test func projectAggregateUnionsTerminalLinksAndExcludesViewerTabs() throws {
        let first = try link(1, .manual)
        let second = try link(2, .branch)
        let viewer = Tab(id: TabID(rawValue: UUID()), project: project, content: .pullRequest(WorkspaceFixtures.pullRequest))
        let refs = projectPullRequests([terminal([first]), viewer, terminal([first, second])])
        #expect(refs.count == 2)
        #expect(Set(refs) == [first.ref, second.ref])
        #expect(projectPullRequests([viewer]).isEmpty)
    }

    private func terminal(_ links: [PullRequestLink] = []) -> Tab {
        Tab(id: TabID(rawValue: UUID()), project: project, content: .terminal(TerminalSession(pullRequests: links)))
    }

    private func workspace(_ tabs: [Tab]) -> WorkspaceState {
        WorkspaceState(projects: [WorkspaceFixtures.resonant], tabs: [project: tabs], theme: WorkspaceFixtures.oldestHouse)
    }

    private func session(_ state: WorkspaceState) throws -> TerminalSession {
        let tab = try #require(state.tabs[project]?.first)
        guard case .terminal(let session) = tab.content else {
            throw TestError.expectedTerminal
        }
        return session
    }

    private func link(_ number: Int, _ source: LinkSource) throws -> PullRequestLink {
        let ref = PullRequestRef(host: "github.com", repo: "example/resonant", number: number)
        let url = try #require(URL(string: "https://\(ref.host)/\(ref.repo)/pull/\(ref.number)"))
        return PullRequestLink(ref: ref, url: url, source: source)
    }

    private enum TestError: Error { case expectedTerminal }
}
