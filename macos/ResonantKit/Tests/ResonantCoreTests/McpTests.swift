import Darwin
import Foundation
import ResonantCore
import Testing

struct McpTests {
    @Test(arguments: [nil, "harness", "tab"] as [String?])
    func initializesAndListsOnlyPermittedTools(token: String?) async throws {
        let socket = try TestSocket()
        let bridge = try BridgeProcess(path: socket.path, token: token)
        let initialized = try bridge.initialize()
        #expect(initialized.id == .string("init"))
        guard case .result(.object(let fields)) = initialized.outcome,
              case .string(let instructions) = fields["instructions"] else {
            Issue.record("Expected initialize to return instructions")
            return
        }
        #expect(fields["protocolVersion"] == .string("2024-11-05"))
        for term in ["status", "notes", "linked pull requests", "todo list", "todos_write", "todos_update"] {
            #expect(instructions.contains(term))
        }

        try bridge.listTools()
        if token != nil {
            let peer = try socket.accept()
            try await peer.negotiate(with: makeRouter(counter: Calls()).makeConnection(), token: token)
        }
        let listed = try bridge.response()
        #expect(listed.id == .integer(1))
        guard case .result(.object(let listing)) = listed.outcome, case .array(let tools) = listing["tools"] else {
            Issue.record("Expected an MCP tool list")
            return
        }
        if token == "tab" {
            #expect(tools.count == 13)
            let append = try #require(tools.first {
                if case .object(let fields) = $0 { return fields["name"] == .string("notes_append") }
                return false
            })
            if case .object(let fields) = append, case .object(let schema) = fields["inputSchema"] {
                #expect(schema["required"] == .array([.string("text")]))
            } else {
                Issue.record("Expected notes_append to have an input schema")
            }
        } else {
            #expect(tools.isEmpty)
            try bridge.append()
            #expect(try bridge.response().outcome == .error(.init(code: .invalidParams)))
        }
        try bridge.finish()
    }

    @Test(arguments: [false, true])
    func answersInitializeAndRefusesToolsWhenResonantIsNotRunning(socketPathSet: Bool) throws {
        let bridge = try BridgeProcess(path: socketPathSet ? "/tmp/rsn-mcp-\(UUID().uuidString).sock" : nil, token: "tab")
        guard case .result = try bridge.initialize().outcome else {
            Issue.record("Expected initialize to succeed without resonant")
            return
        }
        let notRunning = JSONRPC.RPCError(code: .unavailable, data: .string("resonant is not running"))
        try bridge.listTools()
        #expect(try bridge.response().outcome == .error(notRunning))
        try bridge.append()
        #expect(try bridge.response().outcome == .error(notRunning))
        try bridge.finish(stderr: "resonant mcp: resonant is not running; tool calls will fail\n")
    }

    enum Reconnect: CaseIterable {
        case sameInstance, restarted, expired
    }

    @Test(arguments: Reconnect.allCases)
    func droppedToolReplyDoesNotRunTheMutationAgain(reconnect: Reconnect) async throws {
        let socket = try TestSocket()
        let bridge = try BridgeProcess(path: socket.path, token: "tab")
        let calls = Calls()
        let router = makeRouter(counter: calls)
        let initialConnection = router.makeConnection()
        _ = try bridge.initialize()
        try bridge.append()
        let initial = try socket.accept()
        try await initial.negotiate(with: initialConnection, token: "tab")
        let original = try initial.request()
        #expect(original.method == "notes.append")
        #expect(original.params == .object(["text": .string("one idea")]))
        let operation = try #require(original.op)
        #expect(!operation.isRetry)
        #expect(await initialConnection.route(original).outcome == .result(.integer(1)))
        if reconnect == .expired { try await evictOperation(on: initialConnection) }
        try initial.handle.close()

        let peer = try socket.accept()
        let restartedCalls = Calls()
        let next = reconnect == .restarted ? makeRouter(counter: restartedCalls) : router
        let nextConnection = next.makeConnection()
        try await peer.negotiate(with: nextConnection, token: "tab")
        if reconnect == .restarted {
            #expect(try peer.nextRequest() == nil)
        } else {
            let retry = try peer.request()
            #expect(retry.op == .init(client: operation.client, key: operation.key, retry: true))
            #expect(retry.method == original.method)
            #expect(retry.params == original.params)
            try await peer.reply(nextConnection.route(retry))
        }

        let reply = try bridge.response()
        #expect(reply.id == .integer(2))
        if reconnect == .sameInstance {
            #expect(reply.outcome == .result(.object(["content": .array([.object([
                "type": .string("text"), "text": .string("1"),
            ])])])))
        } else {
            #expect(reply.outcome == .error(.init(code: .operationExpired)))
        }
        let expectedCalls = reconnect == .expired ? Int64(ControlProtocol.operationLedgerCapacity + 1) : 1
        #expect(await calls.count == expectedCalls)
        #expect(await restartedCalls.count == 0)
        try bridge.finish()
    }

    private func evictOperation(on connection: ControlRouter.Connection) async throws {
        for key in 0..<ControlProtocol.operationLedgerCapacity {
            let response = await connection.route(.init(
                id: .integer(Int64(key)), method: "notes.append", op: .init(client: "other", key: String(key))
            ))
            guard case .result = response.outcome else { throw CocoaError(.fileWriteUnknown) }
        }
    }

    private func makeRouter(counter: Calls) -> ControlRouter {
        let tab = TabID(rawValue: UUID())
        return ControlRouter(authorizer: Authorizer { token in
            switch token {
            case "tab": .init(scope: .tab(tab), isActive: { true })
            case "harness": .init(scope: .harness, isActive: { true })
            default: nil
            }
        }, registry: .init(handlers: [.notesAppend: { _, _, _ in .integer(await counter.record()) }]))
    }

    private actor Calls {
        private(set) var count: Int64 = 0

        func record() -> Int64 {
            count += 1
            return count
        }
    }
}

private final class BridgeProcess {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let exited = DispatchSemaphore(value: 0)

    init(path: String?, token: String?) throws {
        process.executableURL = Bundle(for: BridgeProcess.self).bundleURL.deletingLastPathComponent().appendingPathComponent("resonant")
        process.arguments = ["mcp"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        var environment: [String: String] = [:]
        environment["RESONANT_SOCKET"] = path
        environment["RESONANT_TAB_TOKEN"] = token
        process.environment = environment
        // waitUntilExit() can wait forever once the test resumes from an await on a different thread than run().
        process.terminationHandler = { [exited] _ in exited.signal() }
        try process.run()
    }

    deinit { if process.isRunning { process.terminate() } }

    private func send(_ line: String) throws {
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    func initialize() throws -> JSONRPC.Response {
        try send(#"{"jsonrpc":"2.0","id":"init","method":"initialize","params":{"protocolVersion":"2024-11-05","clientInfo":{"name":"test","version":"1"},"capabilities":{}}}"#)
        let initialized = try response()
        try send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        return initialized
    }

    func listTools() throws {
        try send(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
    }

    func append() throws {
        try send(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"notes_append","arguments":{"text":"one idea"}}}"#)
    }

    func response() throws -> JSONRPC.Response {
        try #require(try readMcpFrame(JSONRPC.Response.self, from: output.fileHandleForReading))
    }

    func finish(stderr expected: String = "") throws {
        try input.fileHandleForWriting.close()
        #expect(try readMcpFrame(JSONRPC.Response.self, from: output.fileHandleForReading) == nil)
        guard exited.wait(timeout: .now() + 5) == .success else { throw POSIXError(.ETIMEDOUT) }
        #expect(process.terminationStatus == 0)
        try waitForMcpInput(errors.fileHandleForReading)
        #expect(try errors.fileHandleForReading.read(upToCount: 4096) ?? Data() == Data(expected.utf8))
    }
}

private final class TestSocket {
    let path = "/tmp/rsn-mcp-\(UUID().uuidString).sock"
    private let listener: FileHandle

    init() throws {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        listener = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        let length = socklen_t(address.sun_len)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
        }
        guard bound == 0 else { throw POSIXError(.EIO) }
        guard listen(fd, 2) == 0 else {
            unlink(path)
            throw POSIXError(.EIO)
        }
    }

    deinit { unlink(path) }

    func accept() throws -> Peer {
        try waitForMcpInput(listener)
        let fd = Darwin.accept(listener.fileDescriptor, nil, nil)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var noSignal: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw POSIXError(.EIO)
        }
        return Peer(handle: handle)
    }

    struct Peer {
        let handle: FileHandle

        func nextRequest() throws -> JSONRPC.Request? {
            try readMcpFrame(JSONRPC.Request.self, from: handle)
        }

        func request() throws -> JSONRPC.Request { try #require(try nextRequest()) }

        func negotiate(with connection: ControlRouter.Connection, token: String?) async throws {
            let hello = try request()
            #expect(hello.method == "hello")
            if case .object(let fields) = hello.params {
                #expect(fields["token"] == token.map(JSONRPC.Value.string))
            } else {
                Issue.record("Expected hello credentials")
            }
            try await reply(connection.route(hello))
        }

        func reply(_ response: JSONRPC.Response) throws {
            try handle.write(contentsOf: JSONEncoder().encode(response) + Data([0x0A]))
        }
    }
}

private func waitForMcpInput(_ handle: FileHandle) throws {
    var ready = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
    guard poll(&ready, 1, 5_000) == 1 else { throw POSIXError(.ETIMEDOUT) }
}

private func readMcpFrame<T: Decodable>(_ type: T.Type, from handle: FileHandle) throws -> T? {
    var frame = Data()
    while true {
        try waitForMcpInput(handle)
        guard let byte = try handle.read(upToCount: 1), !byte.isEmpty else {
            if frame.isEmpty { return nil }
            throw POSIXError(.EIO)
        }
        if byte == Data([0x0A]) { return try JSONDecoder().decode(type, from: frame) }
        frame.append(byte)
    }
}
