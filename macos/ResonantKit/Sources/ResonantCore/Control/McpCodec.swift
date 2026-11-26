import Foundation

public enum McpCodec {
    public enum Command {
        case listTools
        case callTool(name: String, arguments: [String: JSONRPC.Value])
    }

    private struct Message: Decodable {
        let jsonrpc: JSONRPC.Version
        let id: JSONRPC.ID?
        let method: String
        let params: [String: JSONRPC.Value]?
    }

    private static let latestVersion = "2025-11-25"
    private static let supportedVersions = [latestVersion, "2025-06-18", "2025-03-26", "2024-11-05"]

    public static func response(
        to frame: Data,
        dispatch: (Command) throws -> JSONRPC.Value
    ) -> JSONRPC.Response? {
        guard let message = try? JSONDecoder().decode(Message.self, from: frame) else {
            let validJSON = (try? JSONSerialization.jsonObject(with: frame, options: .fragmentsAllowed)) != nil
            return .init(id: .null, outcome: .error(.init(code: validJSON ? .invalidRequest : .parseError)))
        }
        guard let id = message.id else { return nil }
        do {
            return .init(id: id, outcome: .result(try result(for: message, dispatch: dispatch)))
        } catch let error as JSONRPC.RPCError {
            return .init(id: id, outcome: .error(error))
        } catch {
            return .init(id: id, outcome: .error(.init(code: .internalError)))
        }
    }

    public static func tools(availableTo capabilities: [Capability]) -> [ToolCatalog.Entry] {
        ToolCatalog.entries.filter { $0.mcp != nil && capabilities.contains($0.capability) }
    }

    public static func toolList(_ entries: [ToolCatalog.Entry]) -> JSONRPC.Value {
        .object(["tools": .array(entries.compactMap { entry in
            guard let tool = entry.mcp else { return nil }
            return .object([
                "name": .string(tool.name),
                "description": .string(tool.description),
                "inputSchema": entry.inputSchema,
                "annotations": .object([
                    "readOnlyHint": .bool(entry.operation == .readOnly),
                    "destructiveHint": .bool(tool.destructive),
                    "openWorldHint": .bool(false),
                ]),
            ])
        })])
    }

    private static func result(
        for message: Message,
        dispatch: (Command) throws -> JSONRPC.Value
    ) throws -> JSONRPC.Value {
        switch message.method {
        case "initialize":
            guard case .string(let version) = message.params?["protocolVersion"] else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            return .object([
                "protocolVersion": .string(supportedVersions.contains(version) ? version : latestVersion),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string("resonant"), "version": .string("1.0.0")]),
                "instructions": .string(McpInstructions.text),
            ])
        case "ping":
            return .object([:])
        case "tools/list":
            return try dispatch(.listTools)
        case "tools/call":
            guard case .string(let name) = message.params?["name"] else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            let arguments: [String: JSONRPC.Value]
            switch message.params?["arguments"] {
            case .none: arguments = [:]
            case .object(let fields): arguments = fields
            default: throw JSONRPC.RPCError(code: .invalidParams)
            }
            let result = try dispatch(.callTool(name: name, arguments: arguments))
            guard let text = String(data: try JSONEncoder().encode(result), encoding: .utf8) else {
                throw JSONRPC.RPCError(code: .internalError)
            }
            return .object(["content": .array([.object(["type": .string("text"), "text": .string(text)])])])
        default:
            throw JSONRPC.RPCError(code: .methodNotFound)
        }
    }
}
