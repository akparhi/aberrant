import ResonantCore
import Testing

@Suite("Todos.Identity") struct Todos_Identity {
    @Test func unknownVersionIsUnsupportedAndRecordedOnesGetTheirAdapters() {
        let gate = AgentVersionGate.recorded

        #expect(gate.blockedState(for: .claude, version: "9.9.9") == .unsupported)
        #expect(gate.blockedState(for: .claude, version: nil) == .unsupported)
        #expect(gate.blockedState(for: .codex, version: "2.1.332") == .unsupported)
        #expect(gate.blockedState(for: .claude, version: "2.1.332") == nil)
        #expect(gate.adapters(for: .claude, version: "2.1.332") == [.taskFiles, .transcript])
        #expect(gate.adapters(for: .codex, version: "0.172.0") == [.codexPlan])
    }

    @Test func twoUnhookedSessionsInOneDirectoryAreAmbiguous() {
        let identity = SessionIdentity.resolve([
            SessionClaim(sessionID: "a", directory: "/repo", mapping: .pid),
            SessionClaim(sessionID: "b", directory: "/repo", mapping: .pid),
        ])

        #expect(identity == .ambiguous)
        #expect(identity.blockedState == .ambiguous)
    }

    @Test func noSessionIsUnavailable() {
        #expect(SessionIdentity.resolve([]) == .unavailable)
        #expect(SessionIdentity.resolve([]).blockedState == .unavailable)
    }

    @Test func aSinglePidMappedSessionReadsItsSessionIDDirectory() {
        let identity = SessionIdentity.resolve([SessionClaim(sessionID: "a", directory: "/repo", mapping: .pid)])

        #expect(identity == .mapped(sessionID: "a", taskDirectoryName: "a"))
        #expect(identity.blockedState == nil)
    }

    @Test func aHookMappingBeatsPidOnlyNeighbours() {
        let identity = SessionIdentity.resolve([
            SessionClaim(sessionID: "a", directory: "/repo", mapping: .pid),
            SessionClaim(sessionID: "b", taskListID: "shared", directory: "/repo", mapping: .hook),
        ])

        #expect(identity == .mapped(sessionID: "b", taskDirectoryName: "shared"))
    }

    @Test func sessionsReportingOneTaskListIDShareOneDirectory() {
        let first = SessionClaim(sessionID: "a", taskListID: "pb04-shared", directory: "/x", mapping: .hook)
        let second = SessionClaim(sessionID: "b", taskListID: "pb04-shared", directory: "/y", mapping: .hook)

        #expect(first.taskDirectoryName == second.taskDirectoryName)
        #expect(SessionIdentity.resolve([first]) == .mapped(sessionID: "a", taskDirectoryName: "pb04-shared"))
        #expect(SessionIdentity.resolve([second]) == .mapped(sessionID: "b", taskDirectoryName: "pb04-shared"))
    }
}
