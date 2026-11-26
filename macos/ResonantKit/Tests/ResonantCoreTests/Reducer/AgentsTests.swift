import Foundation
import ResonantCore
import Testing

extension Reducer {
    @Suite struct Agents {
        private let project = WorkspaceFixtures.resonant.id
        private let tab = TabID(rawValue: UUID())
        private let claude = AgentKey(rawValue: "43571:1800000000")
        private let codex = AgentKey(rawValue: "43572:1800000001")

        @Test func clearReplacesSessionAndRejectsItsLateStopAndEnd() throws {
            var state = workspace()
            reduce(&state, tab: tab, hook: .started(AgentInstance(key: claude, agent: "claude", sessionID: "old")))
            let original = try #require(terminal(in: state).foregroundAgent())
            reduce(&state, tab: tab, hook: .cleared(AgentInstance(key: claude, agent: "claude", sessionID: "new")))
            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: "new", .promptSubmitted))

            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: "old", .turnFinished))
            reduce(&state, tab: tab, hook: .ended(agentKey: claude, sessionID: "old"))
            _ = reduce(&state, .agentEvent(tab, .ended(claude, generation: original.generation)))

            let current = try #require(terminal(in: state).foregroundAgent())
            #expect(current.sessionID == "new")
            #expect(current.generation == original.generation + 1)
            #expect(current.activity.status == .working)

            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: "new", .turnFinished))
            #expect(try terminal(in: state).foregroundAgent()?.activity == Activity(unread: true))
            reduce(&state, tab: tab, hook: .ended(agentKey: claude, sessionID: "new"))
            #expect(try terminal(in: state).agents.isEmpty)
        }

        @Test func statusAndExitAffectOnlyTheAddressedInstance() throws {
            var state = workspace(visible: true)
            _ = reduce(&state, .agentEvent(tab, .started(AgentInstance(key: claude, agent: "claude"))))
            _ = reduce(&state, .agentEvent(tab, .started(AgentInstance(key: codex, agent: "codex"))))
            _ = reduce(&state, .signal(tab, claude, .promptSubmitted))
            _ = reduce(&state, .signal(tab, codex, .needsInput))
            #expect(projectStatus(state.tabs[project, default: []]) == .needsInput)

            _ = reduce(&state, .signal(tab, codex, .turnFinished))
            let session = try terminal(in: state)
            #expect(session.foregroundAgent() == nil)
            #expect(session.foregroundAgent(matching: claude)?.activity == Activity(status: .working))
            #expect(session.foregroundAgent(matching: codex)?.activity == Activity())
            #expect(projectStatus(state.tabs[project, default: []]) == .working)

            _ = reduce(&state, .signal(tab, claude, .processExited))
            let remaining = try terminal(in: state)
            #expect(remaining.foregroundAgent(matching: claude) == nil)
            #expect(remaining.foregroundAgent()?.key == codex)
            #expect(projectStatus(state.tabs[project, default: []]) == .idle)
        }

        @Test func versionedLifecycleRejectsAReplayedStartAndAcceptsTheCurrentEnd() throws {
            var state = workspace()
            let first = AgentInstance(key: claude, agent: "claude", generation: 1, sessionID: "old")
            let current = AgentInstance(key: claude, agent: "claude", generation: 2, sessionID: "new")
            _ = reduce(&state, .agentEvent(tab, .started(first)))
            _ = reduce(&state, .agentEvent(tab, .cleared(current)))
            _ = reduce(&state, .agentEvent(tab, .started(first)))
            #expect(try terminal(in: state).foregroundAgent() == current)

            _ = reduce(&state, .agentEvent(tab, .ended(claude, generation: 2)))
            #expect(try terminal(in: state).agents.isEmpty)
        }

        @Test func passiveProgressAppliesOnlyWithoutAnAgent() {
            var state = workspace()
            _ = reduce(&state, .signal(tab, nil, .progress(true)))
            #expect(projectStatus(state.tabs[project, default: []]) == .working)

            _ = reduce(&state, .agentEvent(tab, .started(AgentInstance(key: claude, agent: "claude"))))
            #expect(projectStatus(state.tabs[project, default: []]) == .idle)
            _ = reduce(&state, .signal(tab, nil, .progress(false)))
            _ = reduce(&state, .signal(tab, claude, .processExited))
            #expect(projectStatus(state.tabs[project, default: []]) == .working)
        }

        @Test func toolStatusReachesAnAttachedAgentAndTheLatestReportWins() throws {
            var state = workspace()
            let status = { projectStatus(state.tabs[self.project, default: []]) }
            _ = reduce(&state, .agentEvent(tab, .started(AgentInstance(key: codex, agent: "codex"))))

            _ = reduce(&state, .signal(tab, nil, .setStatus(.working, detail: "running tests")))
            #expect(status() == .working)
            #expect(try terminal(in: state).foregroundAgent()?.activity.detail == "running tests")

            _ = reduce(&state, .signal(tab, codex, .turnFinished))
            #expect(status() == .idle)
            _ = reduce(&state, .signal(tab, codex, .promptSubmitted))
            _ = reduce(&state, .signal(tab, nil, .setStatus(.needsInput, detail: nil)))
            #expect(status() == .needsInput)

            _ = reduce(&state, .signal(tab, codex, .processExited))
            #expect(status() == .idle)
        }

        @Test func keyedToolStatusChangesOnlyItsAgent() throws {
            var state = workspace()
            _ = reduce(&state, .agentEvent(tab, .started(AgentInstance(key: claude, agent: "claude"))))
            _ = reduce(&state, .agentEvent(tab, .started(AgentInstance(key: codex, agent: "codex"))))

            _ = reduce(&state, .signal(tab, claude, .setStatus(.needsInput, detail: "pick a branch")))
            _ = reduce(&state, .signal(tab, codex, .setStatus(.working, detail: nil)))
            let session = try terminal(in: state)
            #expect(session.foregroundAgent(matching: claude)?.activity.status == .needsInput)
            #expect(session.foregroundAgent(matching: claude)?.activity.detail == "pick a branch")
            #expect(session.foregroundAgent(matching: codex)?.activity.status == .working)

            let unhooked = AgentKey(rawValue: "43573:1800000002")
            _ = reduce(&state, .signal(tab, unhooked, .setStatus(.idle, detail: nil)))
            #expect(try terminal(in: state).agents == session.agents)
        }

        @Test func keyedToolStatusFromAnUnattachedAgentSetsTheTab() {
            var state = workspace()
            _ = reduce(&state, .signal(tab, codex, .setStatus(.working, detail: nil)))
            #expect(projectStatus(state.tabs[project, default: []]) == .working)
        }

        private func workspace(visible: Bool = false) -> WorkspaceState {
            WorkspaceState(
                tabs: [project: [Tab(id: tab, project: project, content: .terminal(TerminalSession()))]],
                selectedProject: visible ? project : nil,
                selectedTab: [project: tab],
                theme: WorkspaceFixtures.oldestHouse
            )
        }

        private func terminal(in state: WorkspaceState) throws -> TerminalSession {
            let content = try #require(state.tabs[project]?.first { $0.id == tab }?.content)
            guard case .terminal(let session) = content else { throw AgentsTestError.expectedTerminal }
            return session
        }

        private enum AgentsTestError: Error {
            case expectedTerminal
        }
    }
}
