public enum TabsMethods {
    public static func handlers(
        send: @escaping @Sendable (WorkspaceCommand) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        [.tabRename: { _, params, scope in
            guard case .tab(let tab) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            guard case .object(let fields) = params, fields.count == 1 else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            let title: String?
            switch fields["title"] {
            case .string(let value): title = value
            case .null: title = nil
            default: throw JSONRPC.RPCError(code: .invalidParams)
            }
            try await send(.renameTab(tab, title))
            return .null
        }]
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
