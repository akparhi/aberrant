import Foundation
import AberrantCore
import Testing

extension Reducer.Agents {
    // PB-02 recorded `/compact` as a SessionStart with source `compact`, the same session id and the same Claude process.
    @Suite struct Compact {
        private let project = WorkspaceFixtures.aberrant.id
        private let tab = TabID(rawValue: UUID())
        private let claude = AgentKey(rawValue: "43571:1800000000")
        private let session = "59c2829b-f48b-4c47-80a7-8fa0e8f72c5b"

        @Test func dropsALateStopFromBeforeTheCompact() throws {
            var state = workspace()
            start(&state)
            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: session, .promptSubmitted))
            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: session, .turnFinished))
            _ = reduce(&state, .signal(tab, nil, .viewed))
            let beforeCompact = try #require(terminal(in: state).foregroundAgent())

            compact(&state)
            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: session, .turnFinished))
            _ = reduce(&state, .agentEvent(tab, .ended(claude, generation: beforeCompact.generation)))

            let afterCompact = try #require(terminal(in: state).foregroundAgent())
            #expect(afterCompact.generation == beforeCompact.generation + 1)
            #expect(afterCompact.activity == Activity())

            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: session, .promptSubmitted))
            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: session, .turnFinished))
            #expect(try terminal(in: state).foregroundAgent()?.activity == Activity(unread: true))
        }

        @Test func keepsTheInstanceAndItsTurnAcrossTheCompact() throws {
            var state = workspace()
            start(&state)
            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: session, .promptSubmitted))
            let beforeCompact = try #require(terminal(in: state).foregroundAgent())

            compact(&state)

            var expected = beforeCompact
            expected.generation += 1
            #expect(try terminal(in: state).agents == [expected])

            reduce(&state, tab: tab, hook: .signal(agentKey: claude, sessionID: session, .turnFinished))
            #expect(try terminal(in: state).foregroundAgent()?.activity == Activity(unread: true))
        }

        @Test func stillEndsTheInstanceOnSessionEnd() throws {
            var state = workspace()
            start(&state)
            compact(&state)
            reduce(&state, tab: tab, hook: .ended(agentKey: claude, sessionID: session))
            #expect(try terminal(in: state).agents.isEmpty)
        }

        private func start(_ state: inout WorkspaceState) {
            reduce(&state, tab: tab, hook: .started(instance()))
        }

        private func compact(_ state: inout WorkspaceState) {
            let data = Data("""
            {"hook_event_name":"SessionStart","source":"compact","session_id":"\(session)",
             "transcript_path":"/fixture/\(session).jsonl"}
            """.utf8)
            guard let event = try? HookEvents.decode(data, agentKey: claude) else {
                Issue.record("the recorded compact payload did not decode")
                return
            }
            reduce(&state, tab: tab, hook: event)
        }

        private func instance() -> AgentInstance {
            AgentInstance(
                key: claude, agent: "claude", sessionID: session, taskList: session,
                transcriptPath: "/fixture/\(session).jsonl"
            )
        }

        private func workspace() -> WorkspaceState {
            WorkspaceState(
                tabs: [project: [Tab(id: tab, project: project, content: .terminal(TerminalSession()))]],
                selectedTab: [project: tab],
                theme: WorkspaceFixtures.oldestHouse
            )
        }

        private func terminal(in state: WorkspaceState) throws -> TerminalSession {
            let content = try #require(state.tabs[project]?.first { $0.id == tab }?.content)
            guard case .terminal(let session) = content else { throw CompactTestError.expectedTerminal }
            return session
        }

        private enum CompactTestError: Error {
            case expectedTerminal
        }
    }
}
