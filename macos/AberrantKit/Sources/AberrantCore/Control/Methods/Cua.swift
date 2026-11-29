/// The handlers' view of the computer-use helper. `ComputerUseRuntime` is the only owner of its lifecycle.
public protocol ComputerUseService: Sendable {
    /// Starts the helper daemon unless it already runs, and returns where its proxy should connect. Gives up at
    /// `deadline`.
    func ensure(by deadline: ContinuousClock.Instant) async throws -> CuaPaths
    func status() async -> ComputerUseStatus
}

public struct ComputerUseStatus: Sendable {
    public let running: Bool
    public let paths: CuaPaths

    public init(running: Bool, paths: CuaPaths) {
        self.running = running
        self.paths = paths
    }
}

public enum CuaMethods {
    /// The RPC deadline less the time a launch that gave up takes to clean up, so the caller hears `unavailable`
    /// from a launcher that stopped, never `deadline_exceeded` while it still runs.
    public static let ensureBudget = ControlProtocol.requestTimeout - .seconds(3)

    public static func handlers(computerUse: any ComputerUseService) -> [ControlMethod: MethodRegistry.Handler] {
        [.cuaEnsure: { _, params, _ in
            try requireNoParams(params)
            let paths: CuaPaths
            do {
                paths = try await computerUse.ensure(by: .now.advanced(by: ensureBudget))
            } catch {
                // A helper that is missing or fails to launch is a state the caller can only wait out.
                throw JSONRPC.RPCError(code: .unavailable)
            }
            return .object(endpoint(paths))
        }, .cuaStatus: { _, params, _ in
            try requireNoParams(params)
            let status = await computerUse.status()
            return .object(endpoint(status.paths).merging(["running": .bool(status.running)]) { $1 })
        }]
    }

    static func handle(
        _ method: ControlMethod, params: JSONRPC.Value?, scope: ControlScope
    ) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }

    private static func requireNoParams(_ params: JSONRPC.Value?) throws {
        guard params == nil || params == .object([:]) else { throw JSONRPC.RPCError(code: .invalidParams) }
    }

    private static func endpoint(_ paths: CuaPaths) -> [String: JSONRPC.Value] {
        ["executable": .string(paths.executable.path), "socket": .string(paths.socket.path)]
    }
}
