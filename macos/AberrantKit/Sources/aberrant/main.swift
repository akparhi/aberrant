import Darwin
import Foundation
import AberrantCore

if CommandLine.arguments.dropFirst().first == "--version" {
    let plist = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    guard let version = NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String else {
        FileHandle.standardError.write(Data("aberrant: version unavailable\n".utf8))
        exit(EXIT_FAILURE)
    }
    print("aberrant \(version)")
    exit(EXIT_SUCCESS)
}

let environment = ProcessInfo.processInfo.environment
let arguments = Array(CommandLine.arguments.dropFirst())
// An MCP client waits for an initialize reply, so the bridge must start even with no socket.
guard arguments.first == "mcp" || environment["ABERRANT_SOCKET"]?.isEmpty == false else { exit(EXIT_SUCCESS) }

do {
    let output: Data
    if arguments == ["hello"], let client = try SocketClient.connect(environment: environment) {
        output = try JSONEncoder().encode(client.hello)
    } else {
        output = try await JSONEncoder().encode(runCommand(arguments))
    }
    FileHandle.standardOutput.write(output + Data([0x0A]))
} catch {
    let message: String
    switch error {
    case let rpcError as JSONRPC.RPCError:
        message = JSONRPC.ErrorCode(rawValue: rpcError.code)?.wireName ?? "RPC error \(rpcError.code)"
    case SocketClient.Failure.invalidSocketPath: message = "invalid control socket path"
    case SocketClient.Failure.socket(let code): message = String(cString: strerror(code))
    case SocketClient.Failure.disconnected: message = "control socket disconnected"
    case SocketClient.Failure.deadlineExceeded: message = "deadline_exceeded"
    case SocketClient.Failure.invalidResponse: message = "invalid control response"
    case SocketClient.Failure.unsupportedProtocol: message = "unsupported_protocol"
    case SocketClient.Failure.instanceChanged: message = "server restarted; read state before retrying"
    default: message = "control command failed"
    }
    FileHandle.standardError.write(Data("aberrant: \(message)\n".utf8))
    exit(EXIT_FAILURE)
}

private func runCommand(_ arguments: [String]) async throws -> JSONRPC.Value {
    let operands = Array(arguments.dropFirst())
    switch arguments.first {
    case "browser": return try await BrowserCommand.run(arguments: operands)
    case "cua": return try await CuaCommand.run(arguments: operands)
    case "open", "diff": return try await FileCommand.run(arguments: arguments)
    case "hook": return try await HookCommand.run(arguments: operands)
    case "mcp": return try await McpCommand.run(arguments: operands)
    case "notes": return try await NotesCommand.run(arguments: operands)
    case "notify": return try await NotifyCommand.run(arguments: operands)
    case "pr": return try await PullRequestCommand.run(arguments: operands)
    case "status": return try await StatusCommand.run(arguments: operands)
    case "tab": return try await TabCommand.run(arguments: operands)
    case "todos": return try await TodosCommand.run(arguments: operands)
    case "workspace": return try await WorkspaceCommand.run(arguments: operands)
    default: throw JSONRPC.RPCError(code: .methodNotFound)
    }
}
