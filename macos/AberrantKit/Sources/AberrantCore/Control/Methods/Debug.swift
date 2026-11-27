public struct DebugMethods: Sendable {
    private let snapshot: @Sendable () async throws -> DebugSnapshot
    private let perform: @Sendable (String, String) async throws -> JSONRPC.Value
    private let capture: @Sendable () async throws -> JSONRPC.Value
    private let counters: @Sendable () async throws -> [String: Int64]

    public init(
        snapshot: @escaping @Sendable () async throws -> DebugSnapshot,
        perform: @escaping @Sendable (_ action: String, _ target: String) async throws -> JSONRPC.Value,
        capture: @escaping @Sendable () async throws -> JSONRPC.Value,
        counters: @escaping @Sendable () async throws -> [String: Int64]
    ) {
        self.snapshot = snapshot
        self.perform = perform
        self.capture = capture
        self.counters = counters
    }

    public var handlers: [ControlMethod: MethodRegistry.Handler] {
        [.debugSnapshot: dispatch, .debugPerform: dispatch, .debugCapture: dispatch, .debugCounters: dispatch]
    }

    private func dispatch(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        try Self.requireHarness(scope)
        switch method {
        case .debugSnapshot:
            try Self.requireEmptyParams(params)
            return try await snapshot().value
        case .debugPerform:
            guard case .object(let fields) = params, fields.count == 2,
                  case .string(let action) = fields["action"], case .string(let target) = fields["target"] else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            return try await perform(action, target)
        case .debugCapture:
            try Self.requireEmptyParams(params)
            return try await capture()
        case .debugCounters:
            try Self.requireEmptyParams(params)
            return .object(try await counters().mapValues(JSONRPC.Value.integer))
        default:
            throw JSONRPC.RPCError(code: .methodNotFound)
        }
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        try requireHarness(scope)
        throw JSONRPC.RPCError(code: .methodNotFound)
    }

    private static func requireHarness(_ scope: ControlScope) throws {
        guard scope == .harness else { throw JSONRPC.RPCError(code: .forbidden) }
    }

    private static func requireEmptyParams(_ params: JSONRPC.Value?) throws {
        guard params == nil || params == .object([:]) else { throw JSONRPC.RPCError(code: .invalidParams) }
    }
}
