import Foundation
import AberrantCore
import Testing

@Suite("Todos.CodexPlan") struct Todos_CodexPlan {
    @Test func readsTheLastPlanFromTheRecordedRollout() throws {
        let list = try #require(try CodexPlan.parse(rollout: Self.fixture()))
        #expect(list.source == .codex)
        #expect(list.items.map(\.text) == ["One", "Two"])
        #expect(list.items.map(\.status) == [.completed, .inProgress])
        #expect(Set(list.items.map(\.id)).count == 2)
    }

    @Test func skipsAPartialLastLine() throws {
        var rollout = try Self.fixture()
        rollout.append(contentsOf: Data(#"{"type":"response_item","payload":{"type":"custom_tool_call","na"#.utf8))
        #expect(try CodexPlan.parse(rollout: rollout)?.items.map(\.text) == ["One", "Two"])
    }

    @Test func returnsNilWithoutAPlanCall() throws {
        let meta = Data(#"{"type":"session_meta","payload":{"id":"x"}}"#.utf8 + [0x0A])
        #expect(try CodexPlan.parse(rollout: meta) == nil)
        #expect(try CodexPlan.parse(rollout: Data()) == nil)
    }

    @Test func decodesEscapedStepsAndQuotedKeys() throws {
        let script = #"await tools.update_plan({\"plan\":[{\"step\":\"Say \\\"hi\\\"\",\"status\":\"pending\"}]});"#
        let line = #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"exec","input":"\#(script)"}}"#
        let list = try #require(try CodexPlan.parse(rollout: Data((line + "\n").utf8)))
        #expect(list.items.map(\.text) == [#"Say "hi""#])
    }

    @Test func rejectsAnUnknownStatus() throws {
        let line = #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"exec","input":"tools.update_plan({plan:[{step:\"A\",status:\"blocked\"}]})"}}"#
        #expect(throws: CodexPlan.ParseError.self) { try CodexPlan.parse(rollout: Data((line + "\n").utf8)) }
    }

    private static func fixture() throws -> Data {
        let root = (0..<6).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        return try Data(contentsOf: root.appending(path: "aberrant/fixtures/todos/codex-0.172.0/rollout-excerpt.jsonl"))
    }
}
