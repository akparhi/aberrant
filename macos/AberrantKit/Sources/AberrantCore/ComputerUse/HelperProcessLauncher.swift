import Darwin
import Foundation
import os

/// Opens the computer-use daemon as its own app and runs the helper's tools as child processes.
///
/// It keeps no record of the daemon. The socket's listener and the process table are the truth, so a daemon that a
/// crashed Aberrant left running is adopted and stopped like one this launcher opened. Only processes running this
/// helper's executable with the socket in their argv are adopted or signaled, and only a daemon running the
/// installed build is adopted.
public actor HelperProcessLauncher: ComputerUseLaunching {
    public enum Failure: Error {
        case exited(status: Int32)
        case timedOut
        case daemonExited
        /// Another program listens on the socket. It is left alone.
        case foreignListener(pid_t)
        case shuttingDown
        /// A helper process was still running after SIGKILL.
        case stillRunning
    }

    /// Opens `bundle` as a new app instance and calls back once, off the main thread, with the instance's pid, nil
    /// when it already exited, or the error. The app wires it to LaunchServices.
    public typealias Open = @Sendable (HelperLaunch, @escaping @Sendable (Result<pid_t?, any Error>) -> Void) -> Void

    private struct Lifecycle {
        var shuttingDown = false
        var pendingOpens = 0
    }

    private static let logger = Logger(subsystem: "aberrant", category: "computer-use")
    private static let connectTimeout: Duration = .seconds(1)
    /// How long a process gets to disappear after SIGKILL before `stop` reports it.
    private static let killGrace: Duration = .seconds(1)
    /// How long the leftovers of a launch that gave up get to exit on SIGTERM, so its caller hears back soon after
    /// its deadline.
    static let abandonGrace: Duration = .seconds(1)
    private static let requestTimeout: Duration = .seconds(30)
    /// How long quit waits for pending opens to answer and for the helper's processes to exit on SIGTERM.
    private static let quitWait: Duration = .seconds(5)

    private let paths: CuaPaths
    private let open: Open
    /// Written by `terminateNow` on the main thread at quit, without an actor hop, and by open completions.
    private let lifecycle = OSAllocatedUnfairLock(initialState: Lifecycle())

    public init(paths: CuaPaths, open: @escaping Open) {
        self.paths = paths
        self.open = open
    }

    public func run(_ command: HelperCommand, by deadline: ContinuousClock.Instant) async throws -> Data {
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
        let child = HelperProcess.read(process.processIdentifier)
        let timedOut = OSAllocatedUnfairLock(initialState: false)
        let watchdog = Task {
            try await Task.sleep(until: deadline, clock: .continuous)
            timedOut.withLock { $0 = true }
            child?.signal(SIGKILL)
        }
        defer { watchdog.cancel() }
        var data = Data()
        for try await byte in output.fileHandleForReading.bytes { data.append(byte) }
        for await _ in exit {}
        if timedOut.withLock({ $0 }) { throw Failure.timedOut }
        guard process.terminationStatus == 0 else { throw Failure.exited(status: process.terminationStatus) }
        return data
    }

    /// LaunchServices reports no exit status, so a run the user finished and one that ended without the grant look
    /// the same here.
    public func request(_ launch: HelperLaunch) async throws {
        let pending = try openNewInstance(launch)
        let deadline = ContinuousClock.now.advanced(by: Self.requestTimeout)
        do {
            while true {
                switch pending.state {
                case .failed(let error): throw error
                case .opened(let instance) where !(instance?.isAlive ?? false): return
                case .waiting, .opened, .abandoned: break
                }
                guard ContinuousClock.now < deadline else { throw Failure.timedOut }
                try await Task.sleep(for: .milliseconds(50))
            }
        } catch {
            await giveUp(pending, socket: nil)
            throw error
        }
    }

    public func start(_ launch: HelperLaunch, socket: URL, by deadline: ContinuousClock.Instant) async throws {
        if try daemon(on: socket)?.isCurrentBuild == true { return }
        // A daemon that runs an older build, or runs but does not accept, still holds the socket's lock.
        try await stop(socket: socket, by: min(deadline, .now.advanced(by: Self.abandonGrace)))
        let pending = try openNewInstance(launch)
        do {
            while try daemon(on: socket)?.isCurrentBuild != true {
                if lifecycle.withLock({ $0.shuttingDown }) { throw Failure.shuttingDown }
                switch pending.state {
                case .failed(let error): throw error
                case .opened(let instance) where !(instance?.isAlive ?? false): throw Failure.daemonExited
                case .waiting, .opened, .abandoned: break
                }
                guard ContinuousClock.now < deadline else { throw Failure.timedOut }
                try await Task.sleep(for: .milliseconds(100))
            }
        } catch {
            await giveUp(pending, socket: socket)
            throw error
        }
    }

    public func stop(socket: URL, by deadline: ContinuousClock.Instant) async throws {
        let daemons = try table().servers(socket: socket)
        for daemon in daemons { daemon.signal(SIGTERM) }
        if await Self.exited(daemons, by: deadline) { return }
        // `signal` checks each pid still names the same process before escalating.
        for daemon in daemons { daemon.signal(SIGKILL) }
        guard await Self.exited(daemons, by: .now.advanced(by: Self.killGrace)) else { throw Failure.stillRunning }
    }

    public func serving(socket: URL) async -> ServingHelper? {
        try? daemon(on: socket)
    }

    public func proxyCount(socket: URL) async throws -> Int {
        try table().proxies(socket: socket).count
    }

    /// For `willTerminate`, when no actor hop can finish. Refuses new opens, then stops this helper's daemons and
    /// requests, waiting for opens LaunchServices has not answered yet, and escalates to SIGKILL for any helper
    /// process still running when the wait ends.
    public nonisolated func terminateNow() {
        lifecycle.withLock { $0.shuttingDown = true }
        let deadline = ContinuousClock.now.advanced(by: Self.quitWait)
        var signaled: [HelperProcess] = []
        while ContinuousClock.now < deadline {
            // An unreadable table says nothing about what still runs, so it is read again, never taken as empty.
            let running = try? table().quitTargets(paths)
            for process in running ?? [] where !signaled.contains(process) {
                process.signal(SIGTERM)
                signaled.append(process)
            }
            if running?.isEmpty == true, lifecycle.withLock({ $0.pendingOpens }) == 0 { return }
            usleep(50_000)
        }
        for process in signaled + ((try? table().quitTargets(paths)) ?? []) { process.signal(SIGKILL) }
    }

    /// The daemon accepting on `socket`, nil when none does. Throws when the listener is not this helper.
    private func daemon(on socket: URL) throws -> ServingHelper? {
        guard let pid = HelperSocket.listener(at: socket.path, timeout: Self.connectTimeout) else { return nil }
        let table = try table()
        guard let daemon = table.servers(socket: socket).first(where: { $0.pid == pid }) else {
            Self.logger.error("Not adopting pid \(pid) on \(socket.path, privacy: .public): it is not the helper's daemon")
            throw Failure.foreignListener(pid)
        }
        return ServingHelper(id: .init(pid: daemon.pid, started: daemon.started), isCurrentBuild: table.runsInstalledBuild(daemon))
    }

    private nonisolated func table() throws -> HelperProcessTable {
        try HelperProcessTable.read(executable: paths.executable)
    }

    /// Ends a launch that failed or ran out of time: the instance it opened, now or once LaunchServices answers, and
    /// any daemon left on `socket`.
    private func giveUp(_ pending: PendingOpen, socket: URL?) async {
        var leftovers = socket.flatMap { try? table().servers(socket: $0) } ?? []
        if let instance = pending.abandon() { leftovers.append(instance) }
        for process in leftovers { process.signal(SIGTERM) }
        if await Self.exited(leftovers, by: .now.advanced(by: Self.abandonGrace)) { return }
        for process in leftovers { process.signal(SIGKILL) }
    }

    private nonisolated func openNewInstance(_ launch: HelperLaunch) throws -> PendingOpen {
        let admitted = lifecycle.withLock { state in
            guard !state.shuttingDown else { return false }
            state.pendingOpens += 1
            return true
        }
        guard admitted else { throw Failure.shuttingDown }
        let pending = PendingOpen()
        let requested = HelperProcess.clock()
        let executable = paths.executable
        let lifecycle = lifecycle
        open(launch) { result in
            let instance = result.map { pid in pid.flatMap { HelperProcessTable.process($0, of: executable, startedSince: requested) } }
            let abandoned = pending.complete(instance)
            let quitting = lifecycle.withLock { $0.shuttingDown }
            // `terminateNow` escalates at quit; otherwise the instance gets the same grace as any launch that gave up.
            if let orphan = abandoned ?? (quitting ? try? instance.get() : nil) {
                orphan.signal(SIGTERM)
                if !quitting {
                    Task.detached {
                        try? await Task.sleep(for: Self.abandonGrace)
                        orphan.signal(SIGKILL)
                    }
                }
            }
            lifecycle.withLock { $0.pendingOpens -= 1 }
        }
        return pending
    }

    private static func exited(_ processes: [HelperProcess], by deadline: ContinuousClock.Instant) async -> Bool {
        while processes.contains(where: \.isAlive) {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }
}

/// One open, from the call until LaunchServices answers. The caller may give up first, so whichever of the two
/// learns last that the caller gave up and which instance opened terminates that instance.
private final class PendingOpen: Sendable {
    enum State {
        case waiting
        /// Nil when the instance exited before it could be read.
        case opened(HelperProcess?)
        case failed(any Error)
        case abandoned
    }

    private let current = OSAllocatedUnfairLock(initialState: State.waiting)

    var state: State { current.withLock { $0 } }

    /// Records LaunchServices' answer. Returns the instance when the caller already gave up, for the answer's
    /// handler to terminate.
    func complete(_ result: Result<HelperProcess?, any Error>) -> HelperProcess? {
        current.withLock { state in
            guard case .abandoned = state else {
                state = switch result {
                case .success(let instance): .opened(instance)
                case .failure(let error): .failed(error)
                }
                return nil
            }
            return switch result {
            case .success(let instance): instance
            case .failure: nil
            }
        }
    }

    /// Records that the caller gave up. Returns the instance when it already opened, for the caller to terminate.
    func abandon() -> HelperProcess? {
        current.withLock { state in
            defer { state = .abandoned }
            guard case .opened(let instance) = state else { return nil }
            return instance
        }
    }
}

private extension HelperProcessTable {
    func quitTargets(_ paths: CuaPaths) -> [HelperProcess] {
        servers(socket: paths.socket) + servers(socket: paths.grantsSocket) + requests()
    }
}
