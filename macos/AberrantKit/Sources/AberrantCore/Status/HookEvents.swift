import Foundation

public enum HookEvents {
    public enum Event: Equatable, Sendable {
        case started(AgentInstance)
        case cleared(AgentInstance)
        case signal(agentKey: AgentKey, sessionID: String, StatusSignal)
        case ended(agentKey: AgentKey, sessionID: String)
    }

    public static func decode(
        _ data: Data,
        agentKey: AgentKey,
        version: String? = nil,
        taskListID: String? = nil
    ) throws -> Event? {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        let signal: StatusSignal
        switch payload.name {
        case "SessionStart":
            let instance = AgentInstance(
                key: agentKey,
                agent: "claude",
                sessionID: payload.sessionID,
                taskList: taskListID ?? payload.sessionID,
                transcriptPath: payload.transcriptPath,
                version: version
            )
            return payload.source == "clear" ? .cleared(instance) : .started(instance)
        case "SessionEnd":
            return .ended(agentKey: agentKey, sessionID: payload.sessionID)
        case "UserPromptSubmit": signal = .promptSubmitted
        case "PreToolUse", "PostToolUse": signal = .toolStarted
        case "PermissionRequest", "Notification": signal = .needsInput
        case "Stop": signal = .turnFinished
        case "SubagentStart": signal = .subagentStarted
        case "SubagentStop": signal = .subagentStopped
        default: return nil
        }
        return .signal(agentKey: agentKey, sessionID: payload.sessionID, signal)
    }

    private struct Payload: Decodable {
        let name: String
        let sessionID: String
        let source: String?
        let transcriptPath: String?

        enum CodingKeys: String, CodingKey {
            case name = "hook_event_name"
            case sessionID = "session_id"
            case source
            case transcriptPath = "transcript_path"
        }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            name = try fields.decode(String.self, forKey: .name)
            sessionID = try fields.decode(String.self, forKey: .sessionID)
            guard !sessionID.isEmpty else {
                throw DecodingError.dataCorruptedError(forKey: .sessionID, in: fields, debugDescription: "Empty Claude session ID")
            }
            source = try fields.decodeIfPresent(String.self, forKey: .source)
            transcriptPath = try fields.decodeIfPresent(String.self, forKey: .transcriptPath)
        }
    }
}
