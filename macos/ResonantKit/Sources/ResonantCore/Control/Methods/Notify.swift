public enum NotifyMethods {
    public static func handlers(
        emit: @escaping @Sendable (Effect) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        [.notify: { _, params, scope in
            guard case .tab(let tab) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
            guard case .object(let fields) = params, fields.count == 2,
                  case .string(let title) = fields["title"], case .string(let body) = fields["body"] else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            try await emit(.notify(tab, title: title, body: body))
            return .null
        }]
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
