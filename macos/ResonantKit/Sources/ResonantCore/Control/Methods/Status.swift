public enum StatusMethods {
    public static func handlers(
        send: @escaping @Sendable (WorkspaceCommand) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        let dispatch: MethodRegistry.Handler = { method, params, scope in
            guard case .tab(let tab) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            let signal: StatusSignal
            var agent: AgentKey?
            switch method {
            case .statusSet:
                (signal, agent) = try parseStatus(params)
            case .statusClear:
                guard params == nil || params == .object([:]) else { throw JSONRPC.RPCError(code: .invalidParams) }
                signal = .setStatus(.idle, detail: nil)
            default:
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
            try await send(.signal(tab, agent, signal))
            return .null
        }
        return [.statusSet: dispatch, .statusClear: dispatch]
    }

    /// `agent_key` is optional and absent from the tool schema: `resonant mcp` adds its agent ancestor's key, so two
    /// agents in one tab report separately. Without it the status reaches every agent in the tab.
    private static func parseStatus(_ params: JSONRPC.Value?) throws -> (StatusSignal, AgentKey?) {
        guard case .object(let fields) = params,
              fields.keys.allSatisfy({ ["status", "detail", "agent_key"].contains($0) }) else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        let status: AgentStatus
        switch fields["status"] {
        case .string("idle"): status = .idle
        case .string("working"): status = .working
        case .string("needs_input"): status = .needsInput
        default: throw JSONRPC.RPCError(code: .invalidParams)
        }
        let detail: String?
        switch fields["detail"] {
        case .none: detail = nil
        case .string(let value): detail = value
        default: throw JSONRPC.RPCError(code: .invalidParams)
        }
        let agent: AgentKey?
        switch fields["agent_key"] {
        case .none: agent = nil
        case .string(let value) where !value.isEmpty: agent = AgentKey(rawValue: value)
        default: throw JSONRPC.RPCError(code: .invalidParams)
        }
        return (.setStatus(status, detail: detail), agent)
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
