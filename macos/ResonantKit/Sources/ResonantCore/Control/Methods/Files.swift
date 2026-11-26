public enum FilesMethods {
    /// `project` maps the caller's tab to its project, or nil when the tab is gone.
    /// The caller's tab becomes the opened tab's origin. A repeat of the same path selects the existing tab.
    public static func handlers(
        project: @escaping @Sendable (TabID) async -> ProjectID?,
        send: @escaping @Sendable (WorkspaceCommand) async throws -> Void
    ) -> [ControlMethod: MethodRegistry.Handler] {
        [.fileOpen: { _, params, scope in
            let fields = try parse(params, allowed: ["path", "pin"])
            let path = try requiredPath(fields)
            try await open(.file(path), pin: try flag(fields["pin"]), scope: scope, project: project, send: send)
            return .null
        }, .diffOpen: { _, params, scope in
            let fields = try parse(params, allowed: ["path", "staged", "pin"])
            let path = try requiredPath(fields)
            let content = TabContent.diff(path, staged: try flag(fields["staged"]))
            try await open(content, pin: try flag(fields["pin"]), scope: scope, project: project, send: send)
            return .null
        }]
    }

    private static func open(
        _ content: TabContent, pin: Bool, scope: ControlScope,
        project: @Sendable (TabID) async -> ProjectID?,
        send: @Sendable (WorkspaceCommand) async throws -> Void
    ) async throws {
        guard case .tab(let origin) = scope else { throw JSONRPC.RPCError(code: .forbidden) }
        guard let projectID = await project(origin) else { throw JSONRPC.RPCError(code: .notFound) }
        try await send(.open(projectID, content, pin: pin, origin: origin))
    }

    private static func parse(_ params: JSONRPC.Value?, allowed: Set<String>) throws -> [String: JSONRPC.Value] {
        guard case .object(let fields) = params, Set(fields.keys).isSubset(of: allowed) else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        return fields
    }

    private static func requiredPath(_ fields: [String: JSONRPC.Value]) throws -> RepoPath {
        guard case .string(let value) = fields["path"], !value.isEmpty else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        return RepoPath(rawValue: value)
    }

    private static func flag(_ value: JSONRPC.Value?) throws -> Bool {
        switch value {
        case nil: false
        case .bool(let flag): flag
        default: throw JSONRPC.RPCError(code: .invalidParams)
        }
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
