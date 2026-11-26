import ResonantCore

/// `pr link <url>`, `pr unlink <url>`, `pr list`.
enum PullRequestCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        let method: ControlMethod
        var params: JSONRPC.Value?
        switch arguments.first {
        case "link" where arguments.count == 2: method = .prLink
        case "unlink" where arguments.count == 2: method = .prUnlink
        case "list" where arguments.count == 1: method = .prList
        default: throw JSONRPC.RPCError(code: .invalidParams)
        }
        if arguments.count == 2 { params = .object(["url": .string(arguments[1])]) }
        guard let client = try SocketClient.connect() else { return .null }
        return try client.call(method, params: params)
    }
}
