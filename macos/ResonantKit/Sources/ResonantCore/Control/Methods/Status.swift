public enum StatusMethods {
    public static func handlers(
        send: @escaping @Sendable (WorkspaceCommand) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        let dispatch: MethodRegistry.Handler = { method, params, scope in
            guard case .tab(let tab) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            let signal: StatusSignal
            switch method {
            case .statusSet:
                signal = try parseStatus(params)
            case .statusClear:
                guard params == nil || params == .object([:]) else { throw JSONRPC.RPCError(code: .invalidParams) }
                signal = .setStatus(.idle, detail: nil)
            default:
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
            try await send(.signal(tab, nil, signal))
            return .null
        }
        return [.statusSet: dispatch, .statusClear: dispatch]
    }

    private static func parseStatus(_ params: JSONRPC.Value?) throws -> StatusSignal {
        guard case .object(let fields) = params, fields.keys.allSatisfy({ $0 == "status" || $0 == "detail" }) else {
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
        return .setStatus(status, detail: detail)
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
