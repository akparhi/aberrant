import Darwin
import ResonantCore

enum CuaCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        guard arguments == ["mcp"] else { return try CatalogCommand.run("cua", arguments: arguments) }
        guard let client = try SocketClient.connect(client: "resonant-cua") else { return .null }
        guard case .object(let endpoint) = try client.call(.cuaEnsure),
              case .string(let executable) = endpoint["executable"],
              case .string(let socket) = endpoint["socket"] else { throw JSONRPC.RPCError(code: .internalError) }
        // The helper's proxy takes over this process's stdio, which the agent launched as an MCP server.
        let argv = [executable, "mcp", "--socket", socket].map { strdup($0) } + [nil]
        execv(executable, argv)
        throw SocketClient.Failure.socket(errno)
    }
}
