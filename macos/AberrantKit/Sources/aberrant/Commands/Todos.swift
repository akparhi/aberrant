import Foundation
import AberrantCore

/// `todos set <items-json | ->`, `todos update <id> [--status s] [--text t]`, `todos get`.
enum TodosCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        guard let client = try SocketClient.connect() else { return .null }
        switch arguments.first {
        case "set" where arguments.count == 2:
            let json = arguments[1] == "-" ? FileHandle.standardInput.readDataToEndOfFile() : Data(arguments[1].utf8)
            guard let items = try? JSONDecoder().decode(JSONRPC.Value.self, from: json), case .array = items else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            return try client.call(.todosWrite, params: .object(["items": items]))
        case "update":
            return try client.call(.todosUpdate, params: .object(try updateFields(Array(arguments.dropFirst()))))
        case "get" where arguments.count == 1:
            return try client.call(.todosGet)
        default:
            throw JSONRPC.RPCError(code: .invalidParams)
        }
    }

    private static func updateFields(_ operands: [String]) throws -> [String: JSONRPC.Value] {
        guard let id = operands.first, !id.hasPrefix("--"), operands.count % 2 == 1 else {
            throw JSONRPC.RPCError(code: .invalidParams)
        }
        var fields: [String: JSONRPC.Value] = ["id": .string(id)]
        for index in stride(from: 1, to: operands.count, by: 2) {
            switch operands[index] {
            case "--status": fields["status"] = .string(operands[index + 1])
            case "--text": fields["text"] = .string(operands[index + 1])
            default: throw JSONRPC.RPCError(code: .invalidParams)
            }
        }
        return fields
    }
}
