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
        launcher = HelperProcessLauncher(paths: paths)
        runtime = ComputerUseRuntime(paths: paths, launcher: launcher)
        permissions = PermissionCenter(helper: runtime, host: HostPermissions())
    }
}

extension Composition {
    /// Serves `cua.ensure` and `cua.status` from the helper's runtime, and stops its daemons when the app quits.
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
/// It keeps no record of the daemon. The socket's listener and the process table are the truth, so a daemon that a
/// crashed Aberrant left running is adopted and stopped like one this launcher opened. Only processes running this
/// helper's executable with the socket in their argv are adopted or signaled.
actor HelperProcessLauncher: ComputerUseLaunching {
    enum Failure: Error {
        case exited(status: Int32)
        case timedOut
        case daemonExited
        /// Another program listens on the socket. It is left alone.
        case foreignListener(pid_t)
        case shuttingDown
    }

    /// LaunchServices answers an open once the app checks in or exits, after its 30 s timeout for one that never
    /// checks in, such as a script stub. The launcher watches the socket and process table instead of waiting.
    private enum Opening {
        case opening
        case opened
        case failed(NSError)
    }

    private struct Lifecycle {
        var shuttingDown = false
        var pendingOpens = 0
    }

    private static let logger = Logger(subsystem: "aberrant", category: "computer-use")
    private static let runTimeout: Duration = .seconds(15)
    private static let socketTimeout: Duration = .seconds(10)
    private static let connectTimeout: Duration = .seconds(1)
    private static let stopGrace: Duration = .seconds(5)
    private static let requestTimeout: Duration = .seconds(30)
    /// How long quit waits for a pending open to show up so it can be stopped.
    private static let quitSweep: Duration = .seconds(2)

    private let paths: CuaPaths
    /// Written by `terminateNow` on the main thread at quit, without an actor hop.
    private let lifecycle = OSAllocatedUnfairLock(initialState: Lifecycle())

    init(paths: CuaPaths) {
        self.paths = paths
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
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let watchdog = Task {
            try await Task.sleep(for: Self.runTimeout)
            timedOut.withLock { $0 = true }
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        defer { watchdog.cancel() }
        var data = Data()
        for try await byte in output.fileHandleForReading.bytes { data.append(byte) }
        for await _ in exit {}
        if timedOut.withLock({ $0 }) { throw Failure.timedOut }
        guard process.terminationStatus == 0 else { throw Failure.exited(status: process.terminationStatus) }
        return data
    }

    func request(_ launch: HelperLaunch) async throws {
        let opening = try openNewInstance(launch)
        let deadline = ContinuousClock.now.advanced(by: Self.requestTimeout)
        while true {
            switch opening.withLock({ $0 }) {
            case .failed(let error): throw error
            case .opened where try table().requests().isEmpty: return
            case .opening, .opened: break
            }
            guard ContinuousClock.now < deadline else {
                for process in try table().requests() { process.signal(SIGKILL) }
                throw Failure.timedOut
            }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func start(_ launch: HelperLaunch, socket: URL) async throws {
        if try daemon(on: socket) != nil { return }
        // A daemon that runs but does not accept still holds the socket's lock against a new one.
        try await stop(socket: socket)
        let opening = try openNewInstance(launch)
        let deadline = ContinuousClock.now.advanced(by: Self.socketTimeout)
        while try daemon(on: socket) == nil {
            if lifecycle.withLock({ $0.shuttingDown }) {
                try await stop(socket: socket)
                throw Failure.shuttingDown
            }
            switch opening.withLock({ $0 }) {
            case .failed(let error): throw error
            case .opened where try table().servers(socket: socket).isEmpty: throw Failure.daemonExited
            case .opening, .opened: break
            }
            guard ContinuousClock.now < deadline else {
                try await stop(socket: socket)
                throw Failure.timedOut
            }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    func stop(socket: URL) async throws {
        let daemons = try table().servers(socket: socket)
        for daemon in daemons { daemon.signal(SIGTERM) }
        if await Self.exited(daemons, within: Self.stopGrace) { return }
        // `signal` checks each pid still names the same process before escalating.
        for daemon in daemons { daemon.signal(SIGKILL) }
        _ = await Self.exited(daemons, within: Self.stopGrace)
    }

    func isServing(socket: URL) async -> Bool {
        (try? daemon(on: socket)) != nil
    }

    func proxyCount(socket: URL) async throws -> Int {
        try table().proxies(socket: socket).count
    }

    /// For `willTerminate`, when no actor hop can finish. Refuses new opens, then stops this helper's daemons and
    /// requests, including ones whose open was still pending, escalating to SIGKILL for any that outlive the sweep.
    nonisolated func terminateNow() {
        lifecycle.withLock { $0.shuttingDown = true }
        let deadline = ContinuousClock.now.advanced(by: Self.quitSweep)
        var signaled: [HelperProcess] = []
        while true {
            let running = (try? table().quitTargets(paths)) ?? []
            for process in running where !signaled.contains(process) {
                process.signal(SIGTERM)
                signaled.append(process)
            }
            let pending = lifecycle.withLock { $0.pendingOpens }
            if (pending == 0 && running.isEmpty) || ContinuousClock.now >= deadline { break }
            usleep(50_000)
        }
        for process in signaled { process.signal(SIGKILL) }
    }

    /// The daemon accepting on `socket`, nil when none does. Throws when the listener is not this helper.
    private func daemon(on socket: URL) throws -> HelperProcess? {
        guard let pid = HelperSocket.listener(at: socket.path, timeout: Self.connectTimeout) else { return nil }
        guard let daemon = try table().servers(socket: socket).first(where: { $0.pid == pid }) else {
            Self.logger.error("Not adopting pid \(pid) on \(socket.path, privacy: .public): it is not the helper's daemon")
            throw Failure.foreignListener(pid)
        }
        return daemon
    }

    private nonisolated func table() throws -> HelperProcessTable {
        try HelperProcessTable.read(executable: paths.executable)
    }

    /// What `open -n -g` does. A separate instance, opened in the background, is its own responsible process for TCC.
    private nonisolated func openNewInstance(_ launch: HelperLaunch) throws -> OSAllocatedUnfairLock<Opening> {
        let refused = lifecycle.withLock { state in
            if !state.shuttingDown { state.pendingOpens += 1 }
            return state.shuttingDown
        }
        if refused { throw Failure.shuttingDown }
        let opening = OSAllocatedUnfairLock(initialState: Opening.opening)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.arguments = launch.arguments
        let lifecycle = lifecycle
        NSWorkspace.shared.openApplication(at: launch.bundle, configuration: configuration) { _, error in
            if let error {
                Self.logger.error("Could not open \(launch.bundle.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            opening.withLock { $0 = error.map { .failed($0 as NSError) } ?? .opened }
            lifecycle.withLock { $0.pendingOpens -= 1 }
        }
        return opening
    }

    private static func exited(_ processes: [HelperProcess], within grace: Duration) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: grace)
        while processes.contains(where: \.isAlive) {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }
}

private extension HelperProcessTable {
    func quitTargets(_ paths: CuaPaths) -> [HelperProcess] {
        servers(socket: paths.socket) + servers(socket: paths.grantsSocket) + requests()
    }
}
