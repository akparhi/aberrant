import Darwin
import Dispatch
import Foundation

/// Serves one handler per connection and routes that connection's requests in order.
public final class ControlSocketServer: @unchecked Sendable {
    public typealias Handler = @Sendable (JSONRPC.Request) async -> JSONRPC.Response.Outcome

    private let queue = DispatchQueue(label: "aberrant.control.socket")
    private let queueKey = DispatchSpecificKey<Bool>()
    private let listener: DispatchSourceRead
    private let endpoint: SocketEndpoint
    private let makeHandler: @Sendable () -> Handler
    private var connections: [Int32: SocketConnection] = [:]

    /// Starts listening at an absolute path in a private directory. The factory runs on the socket queue.
    public init(socketPath: String, makeHandler: @escaping @Sendable () -> Handler) throws {
        self.makeHandler = makeHandler
        endpoint = try SocketEndpoint(path: socketPath)
        listener = DispatchSource.makeReadSource(fileDescriptor: endpoint.fd, queue: queue)
        queue.setSpecific(key: queueKey, value: true)
        listener.setEventHandler { [weak self] in self?.acceptConnection() }
        listener.setCancelHandler { [fd = endpoint.fd] in _ = Darwin.close(fd) }
        listener.activate()
    }

    deinit { stop() }

    public func stop() {
        if DispatchQueue.getSpecific(key: queueKey) == true {
            stopOnQueue()
        } else {
            queue.sync { stopOnQueue() }
        }
    }

    private func stopOnQueue() {
        guard !listener.isCancelled else { return }
        listener.cancel()
        endpoint.removeSocket()
        for connection in connections.values { connection.close() }
    }

    private func acceptConnection() {
        guard !listener.isCancelled else { return }
        let fd = Darwin.accept(endpoint.fd, nil, nil)
        guard fd >= 0 else { return }
        do {
            try SocketEndpoint.configure(fd)
        } catch {
            Darwin.close(fd)
            return
        }
        let handler = makeHandler()
        guard !listener.isCancelled else {
            Darwin.close(fd)
            return
        }
        let connection = SocketConnection(fd: fd, queue: queue, handler: handler) { [weak self] in
            self?.connections.removeValue(forKey: fd)
        }
        connections[fd] = connection
        connection.start()
    }
}

private struct SocketEndpoint {
    let fd: Int32
    private let path: String
    private let directory: Int32

    init(path: String) throws {
        var address = try Self.address(path: path)
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent()
        if mkdir(parent.path, 0o700) < 0, errno != EEXIST {
            guard errno == ENOENT else { throw Self.failure() }
            try FileManager.default.createDirectory(at: parent.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard mkdir(parent.path, 0o700) == 0 || errno == EEXIST else { throw Self.failure() }
        }
        let directory = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard directory >= 0 else { throw Self.failure() }
        do {
            var info = stat()
            guard fstat(directory, &info) == 0 else { throw Self.failure() }
            guard info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else { throw POSIXError(.EACCES) }
            // Lock the private directory through shutdown so two starts cannot both reclaim a stale endpoint.
            guard flock(directory, LOCK_EX | LOCK_NB) == 0 else { throw Self.failure() }
            try Self.removeStaleSocket(path: path, address: &address)
            fd = try Self.bindListener(path: path, address: &address)
        } catch {
            Darwin.close(directory)
            throw error
        }
        self.directory = directory
        self.path = path
    }

    func removeSocket() {
        unlink(path)
        Darwin.close(directory)
    }

    private static func address(path: String) throws -> sockaddr_un {
        let bytes = path.utf8
        guard path.hasPrefix("/"), !bytes.contains(0), !path.hasSuffix("/") else { throw POSIXError(.EINVAL) }
        var address = sockaddr_un()
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw POSIXError(.ENAMETOOLONG) }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size - capacity + bytes.count + 1)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    private static func removeStaleSocket(path: String, address: inout sockaddr_un) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            guard errno == ENOENT else { throw failure() }
            return
        }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else { throw POSIXError(.EADDRINUSE) }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw failure() }
        defer { Darwin.close(probe) }
        try configure(probe)
        let length = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(probe, $0, length) }
        }
        guard result < 0, errno == ECONNREFUSED else { throw POSIXError(.EADDRINUSE) }
        guard unlink(path) == 0 else { throw failure() }
    }

    private static func bindListener(path: String, address: inout sockaddr_un) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure() }
        do {
            try configure(fd)
            let length = socklen_t(address.sun_len)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
            }
            guard result == 0 else { throw failure() }
            guard chmod(path, 0o600) == 0, listen(fd, SOMAXCONN) == 0 else {
                let error = failure()
                unlink(path)
                throw error
            }
            return fd
        } catch {
            Darwin.close(fd)
            throw error
        }
    }

    static func configure(_ fd: Int32) throws {
        var enabled: Int32 = 1
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            throw failure()
        }
    }

    private static func failure() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
