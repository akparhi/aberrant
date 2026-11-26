import Darwin
import Foundation
import ResonantCore

final class SocketClient {
    enum Failure: Error {
        case invalidSocketPath
        case socket(Int32)
        case disconnected
        case deadlineExceeded
        case invalidResponse
        case unsupportedProtocol
        case instanceChanged

        var canReconnect: Bool {
            switch self {
            case .disconnected: true
            case .socket(let code): [EPIPE, ECONNRESET, ECONNABORTED, ENOTCONN].contains(code)
            default: false
            }
        }
    }

    private let path: String
    private let identity: ControlProtocol.HelloRequest
    private var connection: Connection?
    let hello: ControlProtocol.HelloResponse

    static func connect(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        client: String = "resonant"
    ) throws -> SocketClient? {
        guard let path = environment["RESONANT_SOCKET"], !path.isEmpty else { return nil }
        return try SocketClient(path: path, identity: .init(client: client, token: environment["RESONANT_TAB_TOKEN"]))
    }

    private init(path: String, identity: ControlProtocol.HelloRequest) throws {
        let (connection, hello) = try Self.negotiate(path: path, identity: identity)
        self.path = path
        self.identity = identity
        self.connection = connection
        self.hello = hello
    }

    func call(_ method: ControlMethod, params: JSONRPC.Value? = nil) throws -> JSONRPC.Value {
        guard let entry = ToolCatalog.entry(for: method) else {
            throw JSONRPC.RPCError(code: .methodNotFound)
        }
        let operation = entry.operation == .keyed ? OperationKey(client: identity.client, key: UUID().uuidString) : nil
        let socket = try connected()
        do {
            return try exchange(on: socket, method: method, params: params, operation: operation)
        } catch let failure as Failure where failure.canReconnect {
            let retry = operation.map { OperationKey(client: $0.client, key: $0.key, retry: true) }
            return try exchange(on: connected(), method: method, params: params, operation: retry)
        }
    }

    private func connected() throws -> Connection {
        if let connection { return connection }
        let (connection, currentHello) = try Self.negotiate(path: path, identity: identity)
        guard currentHello.instance == hello.instance else { throw Failure.instanceChanged }
        self.connection = connection
        return connection
    }

    private func exchange(
        on socket: Connection, method: ControlMethod, params: JSONRPC.Value?, operation: OperationKey?
    ) throws -> JSONRPC.Value {
        do {
            return try socket.exchange(.init(id: .string(UUID().uuidString), method: method.rawValue, params: params, op: operation))
        } catch let error as JSONRPC.RPCError {
            throw error
        } catch {
            connection = nil
            throw error
        }
    }

    private static func negotiate(path: String, identity: ControlProtocol.HelloRequest) throws
        -> (Connection, ControlProtocol.HelloResponse) {
        let socket = try Connection(path: path)
        let params = try JSONDecoder().decode(JSONRPC.Value.self, from: JSONEncoder().encode(identity))
        let response = try socket.exchange(.init(id: .integer(0), method: ControlProtocol.helloMethod, params: params))
        let hello = try JSONDecoder().decode(ControlProtocol.HelloResponse.self, from: JSONEncoder().encode(response))
        guard hello.protocol == ControlProtocol.version else { throw Failure.unsupportedProtocol }
        return (socket, hello)
    }
}

private final class Connection {
    private let fd: Int32
    private var incoming = Data()

    init(path: String) throws {
        var address = sockaddr_un()
        guard !path.utf8.contains(0), path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw SocketClient.Failure.invalidSocketPath
        }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketClient.Failure.socket(errno) }
        do {
            var noSignal: Int32 = 1
            guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
                  fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw SocketClient.Failure.socket(errno) }
            try Self.connect(fd, to: &address)
        } catch {
            close(fd)
            throw error
        }
        self.fd = fd
    }

    deinit { close(fd) }

    func exchange(_ request: JSONRPC.Request) throws -> JSONRPC.Value {
        var frame = try JSONEncoder().encode(request)
        guard frame.count <= ControlProtocol.maximumRequestBytes else {
            throw JSONRPC.RPCError(code: .tooLarge)
        }
        frame.append(0x0A)
        // Give the server's deadline reply time to reach the client.
        let deadline = ContinuousClock.now + ControlProtocol.requestTimeout + .seconds(1)
        try sendFrame(frame, deadline: deadline)
        let line = try readFrame(deadline: deadline)
        guard let response = try? JSONDecoder().decode(JSONRPC.Response.self, from: line), response.id == request.id else {
            throw SocketClient.Failure.invalidResponse
        }
        switch response.outcome {
        case .result(let value): return value
        case .error(let error): throw error
        }
    }

    private static func connect(_ fd: Int32, to address: inout sockaddr_un) throws {
        let length = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, length) }
        }
        if result == 0 { return }
        let code = errno
        guard code == EINPROGRESS || code == EINTR else { throw SocketClient.Failure.socket(code) }
        try wait(fd, for: Int16(POLLOUT), until: ContinuousClock.now + ControlProtocol.requestTimeout)
        var pendingError: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &pendingError, &size) == 0 else {
            throw SocketClient.Failure.socket(errno)
        }
        guard pendingError == 0 else { throw SocketClient.Failure.socket(pendingError) }
    }

    private func sendFrame(_ frame: Data, deadline: ContinuousClock.Instant) throws {
        try frame.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                try Self.wait(fd, for: Int16(POLLOUT), until: deadline)
                let count = Darwin.send(fd, bytes.baseAddress?.advanced(by: sent), bytes.count - sent, 0)
                if count > 0 { sent += count } else { try checkIO(count) }
            }
        }
    }

    private func readFrame(deadline: ContinuousClock.Instant) throws -> Data {
        if let newline = incoming.firstIndex(of: 0x0A) {
            let line = Data(incoming[..<newline])
            incoming.removeSubrange(...newline)
            return line
        }
        var line = incoming
        incoming = Data()
        var chunk = [UInt8](repeating: 0, count: 8_192)
        while true {
            try Self.wait(fd, for: Int16(POLLIN), until: deadline)
            let count = recv(fd, &chunk, chunk.count, 0)
            if count <= 0 {
                try checkIO(count)
                continue
            }
            if let newline = chunk.prefix(count).firstIndex(of: 0x0A) {
                line.append(contentsOf: chunk[..<newline])
                incoming = Data(chunk[(newline + 1)..<count])
                return line
            }
            line.append(contentsOf: chunk.prefix(count))
        }
    }

    private func checkIO(_ count: Int) throws {
        if count == 0 { throw SocketClient.Failure.disconnected }
        let code = errno
        guard code == EINTR || code == EAGAIN || code == EWOULDBLOCK else { throw SocketClient.Failure.socket(code) }
    }

    private static func wait(_ fd: Int32, for events: Int16, until deadline: ContinuousClock.Instant) throws {
        var descriptor = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else { throw SocketClient.Failure.deadlineExceeded }
            let ready = poll(&descriptor, 1, max(1, Int32(remaining / .milliseconds(1))))
            if ready > 0 { return }
            if ready < 0, errno != EINTR { throw SocketClient.Failure.socket(errno) }
        }
    }
}
