import Darwin
import Foundation
import ResonantCore

enum McpCommand {
    static func run(arguments: [String]) async throws -> JSONRPC.Value {
        guard arguments.isEmpty else { throw JSONRPC.RPCError(code: .invalidParams) }
        var bridge = Bridge(environment: ProcessInfo.processInfo.environment)
        let encoder = JSONEncoder()
        while let line = readLine() {
            guard let response = McpCodec.response(to: Data(line.utf8), dispatch: { try bridge.dispatch($0) }) else {
                continue
            }
            var frame = try encoder.encode(response)
            frame.append(0x0A)
            try FileHandle.standardOutput.write(contentsOf: frame)
        }
        // The CLI normally prints a command result; MCP must not emit a trailing frame on EOF.
        exit(EXIT_SUCCESS)
    }

    private struct Bridge {
        let environment: [String: String]
        var client: SocketClient?

        mutating func dispatch(_ command: McpCodec.Command) throws -> JSONRPC.Value {
            do {
                let client = try connect()
                let entries = McpCodec.tools(availableTo: client?.hello.capabilities ?? [])
                switch command {
                case .listTools:
                    return McpCodec.toolList(entries)
                case .callTool(let name, let arguments):
                    guard let client, let entry = entries.first(where: { $0.mcp?.name == name }) else {
                        throw JSONRPC.RPCError(code: .invalidParams)
                    }
                    return try client.call(entry.method, params: .object(arguments))
                }
            } catch SocketClient.Failure.instanceChanged {
                client = nil
                throw JSONRPC.RPCError(code: .operationExpired)
            } catch SocketClient.Failure.deadlineExceeded {
                throw JSONRPC.RPCError(code: .deadlineExceeded)
            } catch SocketClient.Failure.unsupportedProtocol {
                throw JSONRPC.RPCError(code: .unsupportedProtocol)
            } catch is SocketClient.Failure {
                throw JSONRPC.RPCError(code: .unavailable)
            }
        }

        private mutating func connect() throws -> SocketClient? {
            guard let token = environment["RESONANT_TAB_TOKEN"], !token.isEmpty else { return nil }
            if client == nil { client = try SocketClient.connect(environment: environment, client: "resonant-mcp") }
            return client
        }
    }
}
