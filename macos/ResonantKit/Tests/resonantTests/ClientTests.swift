import Darwin
import Foundation
import ResonantCore
import XCTest
@testable import resonant

final class Client: XCTestCase {
    func testHelloNegotiatesOverUnixSocket() throws {
        let server = try TestSocket()
        let (process, stdout, stderr) = try launch(["hello"], environment: server.environment)
        defer { if process.isRunning { process.terminate() } }

        let peer = try server.accept()
        let hello = try peer.request()
        XCTAssertEqual(hello.method, "hello")
        XCTAssertNil(hello.op)
        XCTAssertEqual(hello.params, .object([
            "protocol": .integer(1), "client": .string("resonant"), "token": .string("test-tab-token"),
        ]))
        try peer.reply(to: hello, with: Self.hello(instance: "test-instance"), split: true)

        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(stderr.fileHandleForReading.readDataToEndOfFile(), Data())
        let result = try JSONDecoder().decode(
            ControlProtocol.HelloResponse.self, from: stdout.fileHandleForReading.readDataToEndOfFile()
        )
        XCTAssertEqual(result, .init(instance: "test-instance", capabilities: [.tab]))
    }

    func testNoSocketExitsZeroAndSilent() throws {
        let (process, stdout, stderr) = try launch(["hook", "claude"], environment: ["RESONANT_TAB_TOKEN": "test-tab-token"])
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(stdout.fileHandleForReading.readDataToEndOfFile(), Data())
        XCTAssertEqual(stderr.fileHandleForReading.readDataToEndOfFile(), Data())
    }

    func testDroppedMutationRetriesOnlyAgainstTheSameInstance() async throws {
        for newInstance in ["first", "restarted"] {
            let server = try TestSocket()
            let serving = Task.detached {
                let initial = try server.accept()
                try initial.reply(to: initial.request(), with: Self.hello(instance: "first"))
                let original = try initial.request()
                try initial.handle.close()

                let reconnected = try server.accept()
                let hello = try reconnected.request()
                try reconnected.reply(to: hello, with: Self.hello(instance: newInstance))
                let replay = try reconnected.nextRequest()
                if let replay { try reconnected.reply(to: replay, with: .string("original result")) }
                return (original, hello, replay)
            }

            let client = try XCTUnwrap(SocketClient.connect(environment: server.environment))
            let payload: JSONRPC.Value = .object(["text": .string("one idea")])
            if newInstance == "first" {
                XCTAssertEqual(try client.call(.notesAppend, params: payload), .string("original result"))
            } else {
                XCTAssertThrowsError(try client.call(.notesAppend, params: payload)) { error in
                    guard case SocketClient.Failure.instanceChanged = error else {
                        return XCTFail("Expected an instance change, got \(error)")
                    }
                }
            }
            let (original, hello, replay) = try await serving.value
            XCTAssertEqual(original.method, "notes.append")
            XCTAssertEqual(original.params, payload)
            let operation = try XCTUnwrap(original.op)
            XCTAssertFalse(operation.key.isEmpty)
            XCTAssertFalse(operation.isRetry)
            XCTAssertEqual(hello.method, "hello")
            if newInstance == "first" {
                let retry = try XCTUnwrap(replay)
                XCTAssertEqual(retry.op, .init(client: "resonant", key: operation.key, retry: true))
                XCTAssertEqual(retry.method, original.method)
                XCTAssertEqual(retry.params, original.params)
            } else {
                XCTAssertNil(replay)
            }
        }
    }

    private static func hello(instance: String) -> JSONRPC.Value {
        .object(["instance": .string(instance), "protocol": .integer(1), "capabilities": .array([.string("tab")])])
    }

    private func launch(_ arguments: [String], environment: [String: String]) throws -> (Process, Pipe, Pipe) {
        let process = Process()
        process.executableURL = Bundle(for: Client.self).bundleURL.deletingLastPathComponent().appendingPathComponent("resonant")
        process.arguments = arguments
        process.environment = environment
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        return (process, stdout, stderr)
    }
}

private final class TestSocket: Sendable {
    private let directory: URL
    private let listener: FileHandle
    let environment: [String: String]

    init() throws {
        let directory = URL(fileURLWithPath: "/tmp/rsn-\(UUID().uuidString.prefix(12))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let path = directory.appendingPathComponent("control.sock").path
        do {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else { throw POSIXError(.EIO) }
            let listener = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw POSIXError(.EIO) }
            var address = sockaddr_un()
            address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
            let length = socklen_t(address.sun_len)
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
            }
            guard bound == 0, listen(fd, 2) == 0 else { throw POSIXError(.EIO) }
            self.listener = listener
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        self.directory = directory
        environment = ["RESONANT_SOCKET": path, "RESONANT_TAB_TOKEN": "test-tab-token"]
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func accept() throws -> Peer {
        var ready = pollfd(fd: listener.fileDescriptor, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, 5_000) == 1 else { throw POSIXError(.ETIMEDOUT) }
        let fd = Darwin.accept(listener.fileDescriptor, nil, nil)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        var noSignal: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw POSIXError(.EIO)
        }
        return Peer(handle: handle)
    }

    struct Peer {
        let handle: FileHandle

        func nextRequest() throws -> JSONRPC.Request? {
            var line = Data()
            while let byte = try handle.read(upToCount: 1), !byte.isEmpty {
                if byte == Data([0x0A]) { return try JSONDecoder().decode(JSONRPC.Request.self, from: line) }
                line.append(byte)
            }
            guard line.isEmpty else { throw POSIXError(.EIO) }
            return nil
        }

        func request() throws -> JSONRPC.Request {
            try XCTUnwrap(nextRequest())
        }

        func reply(to request: JSONRPC.Request, with result: JSONRPC.Value, split: Bool = false) throws {
            let response = JSONRPC.Response(id: request.id, outcome: .result(result))
            let data = try JSONEncoder().encode(response)
            if split {
                try handle.write(contentsOf: data)
                try handle.write(contentsOf: Data([0x0A]))
            } else {
                try handle.write(contentsOf: data + Data([0x0A]))
            }
        }
    }
}
