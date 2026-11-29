import AppKit
import Darwin
import os
import AberrantCore

extension Composition {
    /// Serves `cua.ensure` and `cua.status` from one runtime, and stops its daemon when the app quits.
    func wireP4() {
        let paths = CuaPaths(applicationsDirectory: AberrantPaths().applications)
        let launcher = HelperProcessLauncher(socket: paths.socket)
        let runtime = ComputerUseRuntime(paths: paths, launcher: launcher)
        handlers.merge(CuaMethods.handlers(computerUse: runtime)) { $1 }
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in launcher.terminateNow() }
    }
}

/// Runs the computer-use helper's tools and its daemon as child processes of the app.
actor HelperProcessLauncher: ComputerUseLaunching {
    enum Failure: Error {
        case exited(status: Int32)
        case socketTimeout
    }

    private static let socketTimeout: Duration = .seconds(10)
    private static let stopGrace: Duration = .seconds(5)

    private let socket: URL
    private var daemon: (process: Process, exited: Task<Void, Never>)?
    /// The live daemon's pid, read synchronously at app quit, when no actor hop can finish.
    private let daemonPID = OSAllocatedUnfairLock<pid_t?>(initialState: nil)

    init(socket: URL) {
        self.socket = socket
    }

    func run(_ command: HelperCommand) async throws {
        let (process, exited) = try Self.spawn(command)
        await exited.value
        guard process.terminationStatus == 0 else { throw Failure.exited(status: process.terminationStatus) }
    }

    func start(_ command: HelperCommand) async throws {
        await stop()
        let (process, exited) = try Self.spawn(command)
        daemon = (process, exited)
        let pid = process.processIdentifier
        daemonPID.withLock { $0 = pid }
        Task { [daemonPID] in
            await exited.value
            daemonPID.withLock { if $0 == pid { $0 = nil } }
        }
        let deadline = ContinuousClock.now.advanced(by: Self.socketTimeout)
        while !Self.accepts(socket: socket.path) {
            guard process.isRunning else {
                daemon = nil
                throw Failure.exited(status: process.terminationStatus)
            }
            guard ContinuousClock.now < deadline else {
                await stop()
                throw Failure.socketTimeout
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func stop() async {
        guard let (process, exited) = daemon else { return }
        daemon = nil
        let pid = process.processIdentifier
        process.terminate()
        let escalation = Task {
            try await Task.sleep(for: Self.stopGrace)
            kill(pid, SIGKILL)
        }
        await exited.value
        escalation.cancel()
    }

    var isRunning: Bool { daemon?.process.isRunning ?? false }

    /// `aberrant cua mcp` execs into `<helper> mcp --socket <path>`, so the proxies show in the process table.
    func proxyCount(socket: URL) async -> Int {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axww", "-o", "command="]
        let output = Pipe()
        ps.standardOutput = output
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return 0 }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        let suffix = " mcp --socket \(socket.path)"
        return (String(bytes: data, encoding: .utf8) ?? "").split(separator: "\n").count { $0.hasSuffix(suffix) }
    }

    nonisolated func terminateNow() {
        if let pid = daemonPID.withLock({ $0 }) { kill(pid, SIGTERM) }
    }

    private static func spawn(_ command: HelperCommand) throws -> (Process, Task<Void, Never>) {
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let (exit, ended) = AsyncStream<Never>.makeStream()
        process.terminationHandler = { _ in ended.finish() }
        try process.run()
        return (process, Task { for await _ in exit {} })
    }

    private static func accepts(socket path: String) -> Bool {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        } == 0
    }
}
