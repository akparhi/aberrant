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
        /// The agent that spawned this bridge, so its set_status changes that agent alone in a shared tab.
        let agent = AgentAncestry.nearest(.claude, .codex)?.key
        var client: SocketClient?
        var reportedNotRunning = false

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
                    var params = arguments
                    if entry.method == .statusSet {
                        params["agent_key"] = agent.map { .string($0.rawValue) }
                    }
                    return try client.call(entry.method, params: .object(params))
                }
            } catch SocketClient.Failure.instanceChanged {
                client = nil
                throw JSONRPC.RPCError(code: .operationExpired)
            } catch SocketClient.Failure.deadlineExceeded {
                throw JSONRPC.RPCError(code: .deadlineExceeded)
            } catch SocketClient.Failure.unsupportedProtocol {
                throw JSONRPC.RPCError(code: .unsupportedProtocol)
            } catch is SocketClient.Failure {
                throw notRunning()
            }
        }

        private mutating func connect() throws -> SocketClient? {
            guard let token = environment["RESONANT_TAB_TOKEN"], !token.isEmpty else { return nil }
            if client == nil {
                guard let connected = try SocketClient.connect(environment: environment, client: "resonant-mcp") else {
                    throw notRunning()
                }
                client = connected
            }
            return client
        }

        private mutating func notRunning() -> JSONRPC.RPCError {
            if !reportedNotRunning {
                reportedNotRunning = true
                FileHandle.standardError.write(Data("resonant mcp: resonant is not running; tool calls will fail\n".utf8))
            }
            return JSONRPC.RPCError(code: .unavailable, data: .string("resonant is not running"))
        }
    }
}
