import Foundation

public enum ClaudeTranscriptTodos {
    public struct Snapshot: Equatable, Sendable {
        public let parent: TodoList?
        public let subagents: [SubagentList]
    }

    public struct SubagentList: Equatable, Sendable {
        public let agentID: String
        public let toolUseID: String
        public let list: TodoList
    }

    public enum ParseError: Error {
        case invalidTodoWrite
    }

    /// Reads complete JSONL records. Subagent transcripts are keyed by the agent ID in their filenames.
    public static func parse(
        parent: Data,
        subagents: [String: Data] = [:],
        agentEvents: Data = Data()
    ) throws -> Snapshot {
        let transcript = try parseTranscript(parent, as: .parent)
        let links = try agentLinks(in: agentEvents)
        let children = try transcript.calls.compactMap { call -> SubagentList? in
            guard let agentID = links[call], let data = subagents[agentID] else { return nil }
            let child = try parseTranscript(data, as: .subagent(sessionID: call.sessionID, agentID: agentID))
            return child.list.map { SubagentList(agentID: agentID, toolUseID: call.toolUseID, list: $0) }
        }
        return Snapshot(parent: transcript.list, subagents: children)
    }

    private struct AgentCall: Hashable {
        let sessionID: String
        let toolUseID: String
    }

    private enum Scope {
        case parent
        case subagent(sessionID: String, agentID: String)

        func matches(_ record: [String: Any]) -> Bool {
            switch self {
            case .parent:
                record["isSidechain"] as? Bool == false
            case .subagent(let sessionID, let agentID):
                record["isSidechain"] as? Bool == true && record["sessionId"] as? String == sessionID
                    && record["agentId"] as? String == agentID
            }
        }

        var itemIDPrefix: String {
            switch self {
            case .parent: "transcript"
            case .subagent(_, let agentID): "subagent:\(agentID)"
            }
        }
    }

    private static func parseTranscript(_ data: Data, as scope: Scope) throws -> (list: TodoList?, calls: [AgentCall]) {
        var list: TodoList?
        var calls: [AgentCall] = []
        var seenCalls: Set<AgentCall> = []
        for line in completeLines(in: data) {
            guard let record = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  record["type"] as? String == "assistant", scope.matches(record),
                  let message = record["message"] as? [String: Any],
                  let blocks = message["content"] as? [[String: Any]] else { continue }

            for block in blocks where block["type"] as? String == "tool_use" {
                switch block["name"] as? String {
                case "TodoWrite":
                    list = try todoList(from: block, idPrefix: scope.itemIDPrefix)
                case "Agent":
                    guard case .parent = scope, let sessionID = record["sessionId"] as? String,
                          let toolUseID = block["id"] as? String else { continue }
                    let call = AgentCall(sessionID: sessionID, toolUseID: toolUseID)
                    if seenCalls.insert(call).inserted { calls.append(call) }
                default:
                    break
                }
            }
        }
        return (list, calls)
    }

    private static func todoList(from block: [String: Any], idPrefix: String) throws -> TodoList {
        guard let input = block["input"] as? [String: Any],
              let rows = input["todos"] as? [[String: Any]] else { throw ParseError.invalidTodoWrite }
        let items = try rows.enumerated().map { index, row in
            guard let text = row["content"] as? String, let rawStatus = row["status"] as? String,
                  let status = TodoStatus(rawValue: rawStatus) else { throw ParseError.invalidTodoWrite }
            return TodoItem(id: "\(idPrefix):\(index + 1)", text: text, activeText: row["activeForm"] as? String, status: status)
        }
        return TodoList(source: .claude, items: items)
    }

    private static func agentLinks(in data: Data) throws -> [AgentCall: String] {
        var links: [AgentCall: String] = [:]
        for line in completeLines(in: data) {
            guard let event = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  event["hook_event_name"] as? String == "PostToolUse", event["tool_name"] as? String == "Agent",
                  let sessionID = event["session_id"] as? String, let toolUseID = event["tool_use_id"] as? String,
                  let response = event["tool_response"] as? [String: Any],
                  let agentID = response["agentId"] as? String, !agentID.isEmpty else { continue }
            links[AgentCall(sessionID: sessionID, toolUseID: toolUseID)] = agentID
        }
        return links
    }

    private static func completeLines(in data: Data) -> [Data.SubSequence] {
        guard let lastNewline = data.lastIndex(of: 0x0A) else { return [] }
        return data[..<lastNewline].split(separator: 0x0A)
    }
}
