import AppKit
import Darwin
import os
import AberrantCore

/// The computer-use helper's one runtime, and what Settings › Permissions reads and requests through it.
struct ComputerUseHelper {
    let launcher: HelperProcessLauncher
    let runtime: ComputerUseRuntime
    let permissions: PermissionCenter

    init() {
        let paths = CuaPaths(applicationsDirectory: AberrantPaths().applications)
        launcher = HelperProcessLauncher(socket: paths.socket)
        runtime = ComputerUseRuntime(paths: paths, launcher: launcher)
        permissions = PermissionCenter(helper: runtime, host: HostPermissions())
    }
}

extension Composition {
    /// Serves `cua.ensure` and `cua.status` from the helper's runtime, and stops its daemon when the app quits.
    func wireP4() {
        handlers.merge(CuaMethods.handlers(computerUse: computerUse.runtime)) { $1 }
        let launcher = computerUse.launcher
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in launcher.terminateNow() }
    }
}

/// Opens the computer-use daemon through LaunchServices and runs the helper's tools as child processes.
///
/// It keeps no record of the daemon. The socket and the process table are the truth, so a daemon that a crashed
/// Aberrant left running is adopted and stopped like one this launcher opened.
actor HelperProcessLauncher: ComputerUseLaunching {
    enum Failure: Error {
        case exited(status: Int32)
        case daemonExited
        case socketTimeout
    }

    /// LaunchServices answers an open once the app checks in, after its 30 s timeout for one that never does, such as
    /// a script stub. The launcher watches the socket instead of waiting for that answer.
    private enum Opening {
        case opening
        case opened
        case failed(NSError)
    }

    private static let logger = Logger(subsystem: "aberrant", category: "computer-use")
    private static let socketTimeout: Duration = .seconds(10)
    private static let stopGrace: Duration = .seconds(5)

    private let socket: URL

    init(socket: URL) {
        self.socket = socket
    }

    func run(_ command: HelperCommand) async throws -> Data {
        let process = Process()
        process.executableURL = command.executable
        process.arguments = command.arguments
        let output = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let (exit, ended) = AsyncStream<Never>.makeStream()
        process.terminationHandler = { _ in ended.finish() }
        try process.run()
        var data = Data()
        for try await byte in output.fileHandleForReading.bytes { data.append(byte) }
        for await _ in exit {}
        guard process.terminationStatus == 0 else { throw Failure.exited(status: process.terminationStatus) }
        return data
    }

    func open(_ launch: HelperLaunch) {
        _ = Self.openNewInstance(launch)
    }

    func start(_ launch: HelperLaunch) async throws {
        if Self.accepts(socket: socket.path) { return }
        // A daemon that runs but does not accept still holds the socket's lock against a new one.
        await stop()
        let opening = Self.openNewInstance(launch)
        let deadline = ContinuousClock.now.advanced(by: Self.socketTimeout)
        while !Self.accepts(socket: socket.path) {
            switch opening.withLock({ $0 }) {
            case .failed(let error): throw error
            case .opened where Self.processTable().servers(socket: socket).isEmpty: throw Failure.daemonExited
            case .opening, .opened: break
            }
            guard ContinuousClock.now < deadline else {
                await stop()
                throw Failure.socketTimeout
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func stop() async {
        let daemons = Self.processTable().servers(socket: socket)
        for pid in daemons { kill(pid, SIGTERM) }
        if await Self.exited(daemons, within: Self.stopGrace) { return }
        for pid in daemons { kill(pid, SIGKILL) }
        _ = await Self.exited(daemons, within: Self.stopGrace)
    }

    var isRunning: Bool { Self.accepts(socket: socket.path) }

    func proxyCount(socket: URL) async -> Int {
        Self.processTable().proxies(socket: socket)
    }

    /// For `willTerminate`, when no actor hop can finish.
    nonisolated func terminateNow() {
        for pid in Self.processTable().servers(socket: socket) { kill(pid, SIGTERM) }
    }

    /// What `open -n -g` does. A separate instance, opened in the background, is its own responsible process for TCC.
    private static func openNewInstance(_ launch: HelperLaunch) -> OSAllocatedUnfairLock<Opening> {
        let opening = OSAllocatedUnfairLock(initialState: Opening.opening)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.arguments = launch.arguments
        NSWorkspace.shared.openApplication(at: launch.bundle, configuration: configuration) { _, error in
            if let error {
                logger.error("Could not open \(launch.bundle.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            opening.withLock { $0 = error.map { .failed($0 as NSError) } ?? .opened }
        }
        return opening
    }

    private static func processTable() -> HelperProcessTable {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-axww", "-o", "pid=,command="]
        let output = Pipe()
        ps.standardOutput = output
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return HelperProcessTable("") }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        return HelperProcessTable(String(bytes: data, encoding: .utf8) ?? "")
    }

    /// The daemon's parent is launchd, which reaps it, so an exited pid stops answering `kill(pid, 0)`.
    private static func exited(_ pids: [pid_t], within grace: Duration) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: grace)
        while pids.contains(where: { kill($0, 0) == 0 }) {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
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
