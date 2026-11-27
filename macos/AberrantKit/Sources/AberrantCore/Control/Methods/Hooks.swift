import Foundation

public enum HooksMethods {
    public static func handlers(
        apply: @escaping @Sendable (Delivery) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        [.hookEvent: { _, params, scope in
            guard case .tab(let tab) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            if let delivery = try decode(params, tab: tab) { try await apply(delivery) }
            return .null
        }]
    }

    public struct Delivery: Sendable {
        public let tab: TabID
        fileprivate let agent: String
        fileprivate let event: HookEvents.Event
        fileprivate let generation: Int?

        /// Resolve and apply the command on the workspace's state owner without yielding between them.
        public func command(in state: WorkspaceState) -> WorkspaceCommand? {
            switch event {
            case .started(let instance): return .agentEvent(tab, .started(instance))
            case .cleared(let instance): return .agentEvent(tab, .cleared(instance))
            case .signal(let key, let sessionID, let signal):
                guard let session = terminal(in: state) else { return nil }
                if matches(session.foregroundAgent(matching: key), sessionID: sessionID) {
                    return .signal(tab, key, signal)
                }
                if agent == "codex", generation == nil, session.agents.isEmpty {
                    return .signal(tab, nil, signal)
                }
                return nil
            case .ended(let key, let sessionID):
                let instance = terminal(in: state)?.foregroundAgent(matching: key)
                guard let instance, matches(instance, sessionID: sessionID) else { return nil }
                return .agentEvent(tab, .ended(key, generation: instance.generation))
            }
        }

        private func matches(_ instance: AgentInstance?, sessionID: String) -> Bool {
            guard let instance, instance.agent == agent, instance.sessionID == sessionID else { return false }
            return generation == nil || generation == instance.generation
        }

        private func terminal(in state: WorkspaceState) -> TerminalSession? {
            for tabs in state.tabs.values {
                if case .terminal(let session) = tabs.first(where: { $0.id == tab })?.content { return session }
            }
            return nil
        }
    }

    private static func decode(_ params: JSONRPC.Value?, tab: TabID) throws -> Delivery? {
        let invalid = JSONRPC.RPCError(code: .invalidParams)
        guard case .object(let fields) = params,
              case .string(let agent) = fields["agent"], agent == "claude" || agent == "codex",
              case .string(let rawKey) = fields["agent_key"], !rawKey.isEmpty,
              case .string(let name) = fields["event"], !name.isEmpty else { throw invalid }
        let stringFields: Set<String> = [
            "agent", "agent_key", "event", "session_id", "transcript_path", "source", "version", "task_list",
            "agent_id", "tool_name", "notification_type",
        ]
        guard fields.allSatisfy({ field, value in
            if field == "generation", case .integer(let count) = value { return count > 0 }
            if case .string = value { return stringFields.contains(field) }
            return false
        }) else { throw invalid }
        let generation: Int?
        if case .integer(let count) = fields["generation"] { generation = Int(count) } else { generation = nil }
        guard case .string(let sessionID) = fields["session_id"], !sessionID.isEmpty else { throw invalid }

        let key = AgentKey(rawValue: rawKey)
        let event: HookEvents.Event?
        if agent == "claude" {
            var payload: [String: JSONRPC.Value] = ["hook_event_name": .string(name), "session_id": .string(sessionID)]
            payload["source"] = fields["source"]
            for field in ["transcript_path", "agent_id", "tool_name", "notification_type"] { payload[field] = fields[field] }
            let data = try JSONEncoder().encode(JSONRPC.Value.object(payload))
            event = try HookEvents.decode(data, agentKey: key, version: fields.string("version"), taskListID: fields.string("task_list"))
        } else {
            switch name {
            case "SessionStart":
                event = .started(AgentInstance(
                    key: key, agent: agent, sessionID: sessionID,
                    transcriptPath: fields.string("transcript_path"), version: fields.string("version")
                ))
            case "agent-turn-complete": event = .signal(agentKey: key, sessionID: sessionID, .turnFinished)
            default: event = nil
            }
        }
        switch event {
        case .started(var instance):
            instance.generation = generation ?? 0
            return Delivery(tab: tab, agent: agent, event: .started(instance), generation: generation)
        case .cleared(var instance):
            instance.generation = generation ?? 0
            return Delivery(tab: tab, agent: agent, event: .cleared(instance), generation: generation)
        case .some(let event): return Delivery(tab: tab, agent: agent, event: event, generation: generation)
        case nil: return nil
        }
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}

private extension [String: JSONRPC.Value] {
    func string(_ key: String) -> String? {
        guard case .string(let value) = self[key] else { return nil }
        return value
    }
}
