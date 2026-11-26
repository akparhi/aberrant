import ResonantCore

enum TodosCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
