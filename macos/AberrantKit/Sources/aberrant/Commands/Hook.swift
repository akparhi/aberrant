import Foundation
import AberrantCore

enum HookCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        guard let name = arguments.first, let agent = AgentAncestry.Agent(rawValue: name),
              arguments.count == 1 || (agent == .codex && arguments.count == 2) else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        let environment = ProcessInfo.processInfo.environment
        guard let token = environment["ABERRANT_TAB_TOKEN"], !token.isEmpty,
              let ancestry = AgentAncestry.nearest(agent) else { return .null }

        var fields: [String: JSONRPC.Value] = ["agent": .string(name), "agent_key": .string(ancestry.key.rawValue)]
        if arguments.count == 2 {
            let data = Data(arguments[1].utf8)
            guard let event = CodexEvents.decode(data) else { return .null }
            fields["event"] = .string("agent-turn-complete")
            fields["session_id"] = .string(event.sessionID)
        } else {
            let data = try stdinPayload()
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data), !payload.sessionID.isEmpty else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            fields["event"] = .string(payload.event)
            fields["session_id"] = .string(payload.sessionID)
            fields["source"] = payload.source.map(JSONRPC.Value.string)
            fields["transcript_path"] = payload.transcriptPath.map(JSONRPC.Value.string)
            fields["agent_id"] = payload.agentID.map(JSONRPC.Value.string)
            fields["tool_name"] = payload.toolName.map(JSONRPC.Value.string)
            fields["notification_type"] = payload.notificationType.map(JSONRPC.Value.string)
            fields["version"] = (payload.version ?? ancestry.version).map(JSONRPC.Value.string)
            if agent == .claude, let list = environment["CLAUDE_CODE_TASK_LIST_ID"], !list.isEmpty {
                fields["task_list"] = .string(list)
            }
        }
        guard let client = try SocketClient.connect(environment: environment) else { return .null }
        return try client.call(.hookEvent, params: .object(fields))
    }

    private static func stdinPayload() throws -> Data {
        var data = Data()
        let limit = ControlProtocol.maximumRequestBytes
        while let chunk = try FileHandle.standardInput.read(upToCount: min(8_192, limit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= limit else { throw JSONRPC.RPCError(code: .tooLarge) }
        }
        return data
    }

    private struct Payload: Decodable {
        let event: String
        let sessionID: String
        let source: String?
        let transcriptPath: String?
        let version: String?
        let agentID: String?
        let toolName: String?
        let notificationType: String?

        enum CodingKeys: String, CodingKey {
            case event = "hook_event_name"
            case sessionID = "session_id"
            case source, version
            case transcriptPath = "transcript_path"
            case agentID = "agent_id"
            case toolName = "tool_name"
            case notificationType = "notification_type"
        }
    }
}
