import Foundation
import AberrantCore

/// `aberrant open [--pin] <path>` and `aberrant diff [--staged] [--pin] <path>`.
enum FileCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        guard let verb = arguments.first, let method = [("open", ControlMethod.fileOpen), ("diff", .diffOpen)]
            .first(where: { $0.0 == verb })?.1 else { throw JSONRPC.RPCError(code: .methodNotFound) }
        var params: [String: JSONRPC.Value] = [:]
        for argument in arguments.dropFirst() {
            switch argument {
            case "--pin": params["pin"] = .bool(true)
            case "--staged" where method == .diffOpen: params["staged"] = .bool(true)
            case _ where argument.hasPrefix("--") || params["path"] != nil:
                throw JSONRPC.RPCError(code: .invalidParams)
            default: params["path"] = .string(argument)
            }
        }
        guard params["path"] != nil, let client = try SocketClient.connect() else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        return try client.call(method, params: .object(params))
    }
}
