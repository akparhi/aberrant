import Foundation
import AberrantCore
import Testing

@Suite("Todos.PidFallback") struct Todos_PidFallback {
    private static let sessionID = "6d69290c-2b22-4ab7-81e6-096e7ff4e396"

    private func records() throws -> [ClaudeSessionRecord] {
        let root = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let dir = root.appending(path: "aberrant/fixtures/todos/claude-2.1.332/sessions")
        return try ["70191", "75594"].map { try SessionPidFallback.parse(Data(contentsOf: dir.appending(path: "\($0).json"))) }
    }

    private let launcher = ForegroundProcess(pid: 70162, startTime: "Thu Nov 26 13:35:01 2026")

    @Test func mapsClaudeThatIsNotTheGroupLeader() throws {
        let group = [launcher, ForegroundProcess(pid: 70191, startTime: "Thu Nov 26 13:35:02 2026")]
        #expect(SessionPidFallback.sessionID(group: group, records: try records()) == Self.sessionID)
        let resumed = [ForegroundProcess(pid: 75574, startTime: "x"), ForegroundProcess(pid: 75594, startTime: "Thu Nov 26 13:37:04 2026")]
        #expect(SessionPidFallback.sessionID(group: resumed, records: try records()) == Self.sessionID)
    }

    @Test func toleratesPaddedDayInStartTime() throws {
        let rec = ClaudeSessionRecord(pid: 5, sessionId: "s", procStart: "Thu Nov  6 13:35:02 2026")
        let group = [ForegroundProcess(pid: 5, startTime: "Thu Nov 6 13:35:02 2026")]
        #expect(SessionPidFallback.sessionID(group: group, records: [rec]) == "s")
    }

    @Test func returnsNoneOnStartTimeMismatch() throws {
        let group = [launcher, ForegroundProcess(pid: 70191, startTime: "Fri Nov 27 09:00:00 2026")]
        #expect(SessionPidFallback.sessionID(group: group, records: try records()) == nil)
    }

    @Test func returnsNoneWithoutClaudeInGroup() throws {
        let group = [launcher, ForegroundProcess(pid: 70200, startTime: "Thu Nov 26 13:35:02 2026")]
        #expect(SessionPidFallback.sessionID(group: group, records: try records()) == nil)
        #expect(SessionPidFallback.sessionID(group: [], records: try records()) == nil)
    }

    @Test func returnsNoneWhenGroupHoldsTwoSessions() {
        let records = [ClaudeSessionRecord(pid: 1, sessionId: "a", procStart: "t"), ClaudeSessionRecord(pid: 2, sessionId: "b", procStart: "t")]
        let group = [ForegroundProcess(pid: 1, startTime: "t"), ForegroundProcess(pid: 2, startTime: "t")]
        #expect(SessionPidFallback.sessionID(group: group, records: records) == nil)
    }
}
