import ResonantCore

enum StatusCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
