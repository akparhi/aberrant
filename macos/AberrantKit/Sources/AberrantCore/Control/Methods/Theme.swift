public enum ThemeMethods {
    public static func handlers(
        send: @escaping @Sendable (WorkspaceCommand) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        let dispatch: MethodRegistry.Handler = { method, params, scope in
            guard scope == .harness else { throw JSONRPC.RPCError(code: .forbidden) }
            switch method {
            case .workspaceThemeSet:
                guard case .object(let fields) = params, fields.count == 2,
                      case .string(let ghostty) = fields["ghostty"], case .string(let claude) = fields["claude"] else {
                    throw JSONRPC.RPCError(code: .invalidParams)
                }
                try await send(.setTheme(.init(ghostty: ghostty, claude: claude)))
            case .workspaceThemeCycle:
                guard params == nil || params == .object([:]) else { throw JSONRPC.RPCError(code: .invalidParams) }
                try await send(.cycleTheme)
            default:
                throw JSONRPC.RPCError(code: .methodNotFound)
            }
            return .null
        }
        return [.workspaceThemeSet: dispatch, .workspaceThemeCycle: dispatch]
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
