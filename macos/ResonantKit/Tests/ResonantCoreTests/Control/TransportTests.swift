import Darwin
import Dispatch
import Foundation
import ResonantCore
import Testing

struct TransportTests {
    @Test func splitFrameCanDivideAUTF8Character() async throws {
        try await withServer { _, client in
            let request = Data(#"{"jsonrpc":"2.0","id":1,"method":"café"}"#.utf8) + Data([10])
            let split = try #require(request.firstIndex(of: 0xC3)) + 1
            try client.send(request.prefix(split))
            var readiness = pollfd(fd: client.fd, events: Int16(POLLIN), revents: 0)
            #expect(poll(&readiness, 1, 100) == 0)
            try client.send(request.dropFirst(split))
            #expect(try await client.receive() == .init(id: .integer(1), outcome: .result(.string("café"))))
        }
    }

    @Test func coalescedFramesReceiveSeparateOrderedResponses() async throws {
        try await withServer { _, client in
            try client.send(request(1) + request(2))
            #expect(try await client.receive() == response(1))
            #expect(try await client.receive() == response(2))
        }
    }

    @Test func acceptsOneMiBAndRejectsOneMoreByteWithoutWaitingForNewline() async throws {
        try await withServer { _, client in
            var frame = request(1).dropLast()
            frame.append(Data(repeating: 32, count: 1_048_576 - frame.count))
            try client.send(frame + Data([10]))
            #expect(try await client.receive() == response(1))
            try client.send(frame + Data([32]))
            #expect(try await client.receive() == .init(id: .null, outcome: .error(.init(code: .tooLarge))))
            #expect(try await client.receive() == nil)
        }
    }

    @Test func closesAStalledPartialFrame() async throws {
        try await withServer { _, client in
            let started = ContinuousClock.now
            try client.send(request(1).dropLast())
            #expect(try await client.receive() == nil)
            #expect(started.duration(to: .now) >= .seconds(5))
        }
    }

    @Test func malformedFramesDoNotDiscardTheNextRequest() async throws {
        try await withServer { _, client in
            let invalidRequest = Data("{}\n".utf8)
            try client.send(Data([0xFF, 10]) + invalidRequest + request(3))
            #expect(try await client.receive() == .init(id: .null, outcome: .error(.init(code: .parseError))))
            #expect(try await client.receive() == .init(id: .null, outcome: .error(.init(code: .invalidRequest))))
            #expect(try await client.receive() == response(3))
        }
    }

    @Test func endOfFileDropsTheUnterminatedTail() async throws {
        try await withServer { _, client in
            try client.send(request(1) + request(2).dropLast())
            try Self.check(shutdown(client.fd, SHUT_WR))
            #expect(try await client.receive() == response(1))
            #expect(try await client.receive() == nil)
        }
    }

    @Test func deadlineRepliesEvenWhenHandlerHasNotReturned() async throws {
        let gate = DispatchGroup()
        gate.enter()
        defer { gate.leave() }
        try await withServer(makeHandler: {
            { _ in
                await withCheckedContinuation { continuation in
                    gate.notify(queue: .global()) { continuation.resume() }
                }
                return .result(.null)
            }
        }, { _, client in
            try client.send(request(7))
            #expect(try await client.receive() == .init(id: .integer(7), outcome: .error(.init(code: .deadlineExceeded))))
            #expect(try await client.receive() == nil)
        })
    }

    @Test func privateEndpointCannotBeReplacedByASecondListenerAndCanRestart() async throws {
        try await withServer { server, client in
            let parent = URL(fileURLWithPath: client.path).deletingLastPathComponent().path
            var info = stat()
            try Self.check(lstat(parent, &info))
            #expect(info.st_mode & 0o777 == 0o700)
            try Self.check(lstat(client.path, &info))
            #expect(info.st_mode & 0o777 == 0o600)
            #expect(throws: POSIXError.self) { try ControlSocketServer(socketPath: client.path) { TransportTests.echo } }
            try client.send(request(1))
            #expect(try await client.receive() == response(1))
            server.stop()
            #expect(try await client.receive() == nil)
            #expect(!FileManager.default.fileExists(atPath: client.path))
            let restarted = try ControlSocketServer(socketPath: client.path) { TransportTests.echo }
            defer { restarted.stop() }
            let next = try Client(path: client.path)
            try next.send(request(2))
            #expect(try await next.receive() == response(2))
        }
    }

    @Test func startupReclaimsAStaleSocket() async throws {
        try await withServer(prepare: { path in
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            try Self.check(fd)
            defer { Darwin.close(fd) }
            try Self.withSocketAddress(path) { try Self.check(bind(fd, $0, $1)) }
        }, { _, client in
            try client.send(request(1))
            #expect(try await client.receive() == response(1))
        })
    }

    private static let echo: ControlSocketServer.Handler = { .result(.string($0.method)) }

    private func request(_ id: Int64) -> Data {
        Data((#"{"jsonrpc":"2.0","id":\#(id),"method":"hello"}"# + "\n").utf8)
    }

    private func response(_ id: Int64) -> JSONRPC.Response {
        .init(id: .integer(id), outcome: .result(.string("hello")))
    }

    private func withServer(
        makeHandler: @escaping @Sendable () -> ControlSocketServer.Handler = { TransportTests.echo },
        prepare: ((String) throws -> Void)? = nil,
        _ body: (ControlSocketServer, Client) async throws -> Void
    ) async throws {
        let root = "/tmp/rsn-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        let path = root + "/state/control.sock"
        if let prepare {
            try FileManager.default.createDirectory(
                atPath: root + "/state", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
            )
            try prepare(path)
        }
        let server = try ControlSocketServer(socketPath: path, makeHandler: makeHandler)
        defer { server.stop() }
        try await body(server, Client(path: path))
    }

    private static func check(_ result: Int32) throws {
        guard result >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    private static func withSocketAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) throws -> Void) rethrows {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        try withUnsafePointer(to: &address) {
            try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { try body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private final class Client: @unchecked Sendable {
        let fd: Int32
        let path: String
        private var input = Data()

        init(path: String) throws {
            self.path = path
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            try check(fd)
            do {
                var timeout = timeval(tv_sec: 14, tv_usec: 0)
                var enabled: Int32 = 1
                try check(setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)))
                try check(setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)))
                try check(setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)))
                try withSocketAddress(path) { try check(connect(fd, $0, $1)) }
            } catch {
                Darwin.close(fd)
                throw error
            }
            self.fd = fd
        }

        deinit { Darwin.close(fd) }

        func send(_ data: Data) throws {
            var remaining = data
            while !remaining.isEmpty {
                let count = remaining.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, $0.count, 0) }
                if count < 0, errno == EINTR { continue }
                try check(Int32(count))
                guard count > 0 else { throw POSIXError(.EPIPE) }
                remaining = remaining.dropFirst(count)
            }
        }

        /// Blocks a GCD thread, not a cooperative one: the server's handler tasks need the cooperative pool to reply.
        func receive() async throws -> JSONRPC.Response? {
            let response = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global().async { continuation.resume(with: Result { try self.receiveBlocking() }) }
            }
            if response == nil { #expect(input.isEmpty) }
            return response
        }

        private func receiveBlocking() throws -> JSONRPC.Response? {
            while true {
                if let newline = input.firstIndex(of: 10) {
                    let frame = input.prefix(upTo: newline)
                    input = input.suffix(from: input.index(after: newline))
                    return try JSONDecoder().decode(JSONRPC.Response.self, from: frame)
                }
                var chunk = Data(count: 4096)
                let count = chunk.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
                if count < 0, errno == EINTR { continue }
                try check(Int32(count))
                if count == 0 { return nil }
                input.append(chunk.prefix(count))
            }
        }
    }
}
