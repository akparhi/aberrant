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
        case "PreToolUse", "PostToolUse", "PostToolUseFailure":
            // A subagent works under the lead session; its tool calls would flip a waiting lead back to working.
            guard payload.agentID == nil else { return nil }
            // AskUserQuestion waits on the user from PreToolUse on, before its PermissionRequest arrives.
            let asks = payload.name == "PreToolUse" && payload.toolName == "AskUserQuestion"
            signal = asks ? .needsInput : .toolStarted
        case "PermissionRequest", "Elicitation": signal = .needsInput
        // idle_prompt fires after a minute at the prompt, which is idle, not a question.
        case "Notification":
            guard payload.notificationType == "permission_prompt" || payload.notificationType == "elicitation_dialog"
            else { return nil }
            signal = .needsInput
        case "Stop", "StopFailure": signal = .turnFinished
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
        let agentID: String?
        let toolName: String?
        let notificationType: String?

        enum CodingKeys: String, CodingKey {
            case name = "hook_event_name"
            case sessionID = "session_id"
            case source
            case transcriptPath = "transcript_path"
            case agentID = "agent_id"
            case toolName = "tool_name"
            case notificationType = "notification_type"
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
            agentID = try fields.decodeIfPresent(String.self, forKey: .agentID).flatMap { $0.isEmpty ? nil : $0 }
            toolName = try fields.decodeIfPresent(String.self, forKey: .toolName)
            notificationType = try fields.decodeIfPresent(String.self, forKey: .notificationType)
        }
    }
}
