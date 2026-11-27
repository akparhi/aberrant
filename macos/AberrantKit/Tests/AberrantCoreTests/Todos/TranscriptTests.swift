import Foundation
import AberrantCore
import Testing

@Suite("Todos.Transcript") struct Todos_Transcript {
    private static let sessionID = "6d69290c-2b22-4ab7-81e6-096e7ff4e396"
    private static let agentID = "ae6830d91e9172dac"
    private static let toolUseID = "toolu_018dQeg9QNHGRDy75gZD7rxq"

    @Test func joinsCapturedChildListToTheAgentCall() throws {
        let fixture = try Self.fixture()
        let result = try ClaudeTranscriptTodos.parse(
            parent: fixture.parent, subagents: [Self.agentID: fixture.child], agentEvents: fixture.events
        )

        let parent = try #require(result.parent)
        #expect(parent.source == .claude)
        let parentItem = try #require(parent.items.only)
        #expect(parentItem.text == "Count buttons")
        #expect(parentItem.status == .inProgress)
        #expect(parentItem.activeText == "Counting buttons")

        let child = try #require(result.subagents.only)
        #expect(child.agentID == Self.agentID)
        #expect(child.toolUseID == Self.toolUseID)
        let childItem = try #require(child.list.items.only)
        #expect(childItem.text == "Fold paper")
        #expect(childItem.status == .completed)
        #expect(childItem.parentID == nil)
        #expect(childItem.id != parentItem.id)
    }

    @Test func requiresTheAgentCallAndChildToMatchTheHookEvent() throws {
        let fixture = try Self.fixture()
        let events = try #require(String(bytes: fixture.events, encoding: .utf8))
        let otherCall = Data(events.replacingOccurrences(of: Self.toolUseID, with: "other-call").utf8)
        let otherSession = Data(events.replacingOccurrences(of: Self.sessionID, with: "other-session").utf8)
        let child = try #require(String(bytes: fixture.child, encoding: .utf8))
        let otherAgent = Data(child.replacingOccurrences(of: Self.agentID, with: "other-agent").utf8)
        let foreignChild = Data(child.replacingOccurrences(of: Self.sessionID, with: "other-session").utf8)

        for (events, child) in [(otherCall, fixture.child), (otherSession, fixture.child),
                                (fixture.events, otherAgent), (fixture.events, foreignChild)] {
            let result = try ClaudeTranscriptTodos.parse(
                parent: fixture.parent, subagents: [Self.agentID: child], agentEvents: events
            )
            #expect(result.subagents.isEmpty)
            #expect(result.parent?.items.map(\.text) == ["Count buttons"])
        }
    }

    @Test func retainsTheLatestCompleteWriteUntilTheNextRecordEnds() throws {
        var parent = try Self.fixture().parent
        let clear = #"{"type":"assistant","isSidechain":false,"message":{"content":[{"type":"tool_use","name":"TodoWrite","input":{"todos":[]}}]}}"#
        parent.append(contentsOf: clear.utf8.dropLast())
        #expect(try ClaudeTranscriptTodos.parse(parent: parent).parent?.items.map(\.text) == ["Count buttons"])
        parent.append(contentsOf: clear.utf8.suffix(1))
        #expect(try ClaudeTranscriptTodos.parse(parent: parent).parent?.items.map(\.text) == ["Count buttons"])
        parent.append(0x0A)
        #expect(try ClaudeTranscriptTodos.parse(parent: parent).parent?.items == [])
    }

    private static func fixture() throws -> (parent: Data, child: Data, events: Data) {
        let root = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in
            url.deletingLastPathComponent()
        }
        let fixture = root.appending(path: "aberrant/fixtures/todos/claude-2.1.332")
        let project = fixture.appending(path: "projects/-fixture-workspace")
        return try (
            Data(contentsOf: project.appending(path: "\(sessionID).jsonl")),
            Data(contentsOf: project.appending(path: "\(sessionID)/subagents/agent-\(agentID).jsonl")),
            Data(contentsOf: fixture.appending(path: "subagent-events.jsonl"))
        )
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
