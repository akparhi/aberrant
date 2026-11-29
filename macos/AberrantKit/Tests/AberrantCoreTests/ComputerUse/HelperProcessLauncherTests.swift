import Darwin
import Foundation
import AberrantCore
import Testing

/// Runs real processes. A re-signed copy of `/usr/bin/yes` at the helper's path stands in for `cua-driver`: it runs
/// with whatever argv it gets, never listens, and exits on SIGTERM. The stand-in for LaunchServices starts it after a
/// delay and answers at once, so a test controls when an open answers relative to the launcher's deadlines.
@Suite("ComputerUse.HelperProcessLauncher", .serialized) final class ComputerUse_HelperProcessLauncher {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("helper-launcher-\(UUID().uuidString)")
    let paths: CuaPaths
    let spawned = Spawned()

    init() throws {
        paths = CuaPaths(applicationsDirectory: root, temporaryDirectory: URL(fileURLWithPath: "/tmp"))
        try FileManager.default.createDirectory(at: paths.executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/usr/bin/yes"), to: paths.executable)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--sign", "-", "--force", paths.executable.path]
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        try #require(sign.terminationStatus == 0, "codesign failed for \(paths.executable.path)")
    }

    deinit {
        spawned.killAll()
        try? FileManager.default.removeItem(at: root)
    }

    var serve: HelperLaunch {
        HelperLaunch(bundle: paths.helperBundle, arguments: ["serve", "--socket", paths.socket.path])
    }

    func launcher(openingAfter delay: Duration) -> HelperProcessLauncher {
        let executable = paths.executable
        let spawned = spawned
        return HelperProcessLauncher(paths: paths) { launch, done in
            let (seconds, attoseconds) = delay.components
            DispatchQueue.global().asyncAfter(deadline: .now() + Double(seconds) + Double(attoseconds) / 1e18) {
                done(Result { try spawned.spawn(executable, launch.arguments) }.map(Optional.some))
            }
        }
    }

    @Test func aLaunchThatGaveUpStopsTheInstanceLaunchServicesOpensAfterwards() async throws {
        let launcher = launcher(openingAfter: .milliseconds(1_500))
        let begun = ContinuousClock.now
        await #expect(throws: HelperProcessLauncher.Failure.self) {
            try await launcher.start(self.serve, socket: self.paths.socket, by: .now.advanced(by: .milliseconds(300)))
        }
        #expect(ContinuousClock.now - begun < .seconds(1))
        #expect(spawned.pids.isEmpty)

        let late = try await spawned.first(within: .seconds(3))
        #expect(try await spawned.exits(late, within: .seconds(2)))
    }

    @Test func aStartThatNeverServesGivesUpByItsDeadlineAndStopsWhatItOpened() async throws {
        let launcher = launcher(openingAfter: .zero)
        let begun = ContinuousClock.now
        await #expect(throws: HelperProcessLauncher.Failure.self) {
            try await launcher.start(self.serve, socket: self.paths.socket, by: .now.advanced(by: .seconds(1)))
        }
        #expect(ContinuousClock.now - begun < .milliseconds(2_500))
        #expect(try await spawned.exits(try #require(spawned.pids.first), within: .seconds(1)))
    }

    @Test func quitWaitsForAnOpenLaunchServicesHasNotAnsweredAndStopsItsInstance() async throws {
        let launcher = launcher(openingAfter: .seconds(1))
        let (serve, socket) = (serve, paths.socket)
        let starting = Task { try await launcher.start(serve, socket: socket, by: .now.advanced(by: .seconds(10))) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(spawned.pids.isEmpty)

        await Task.detached { launcher.terminateNow() }.value
        let instance = try #require(spawned.pids.first, "quit returned before the pending open answered")
        #expect(try await spawned.exits(instance, within: .milliseconds(500)))
        await #expect(throws: HelperProcessLauncher.Failure.self) { try await starting.value }
        await #expect(throws: HelperProcessLauncher.Failure.self) { try await launcher.request(self.serve) }
    }

    @Test func aRequestReturnsWhenItsOwnInstanceExitsWhateverElseRuns() async throws {
        let other = try spawned.spawn(paths.executable, [HelperProcessTable.requestFlag])
        let launcher = launcher(openingAfter: .zero)
        let probe = HelperLaunch(bundle: paths.helperBundle, arguments: [HelperProcessTable.requestFlag])
        let request = Task { try await launcher.request(probe) }
        let own = try await spawned.next(after: other, within: .seconds(2))
        kill(own, SIGTERM)

        try await request.value
        #expect(spawned.isRunning(other))
    }

    @Test func aToolStillRunningAtItsDeadlineIsKilled() async {
        let launcher = launcher(openingAfter: .zero)
        let begun = ContinuousClock.now
        await #expect(throws: HelperProcessLauncher.Failure.self) {
            try await launcher.run(HelperCommand(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"]),
                                   by: .now.advanced(by: .milliseconds(300)))
        }
        #expect(ContinuousClock.now - begun < .seconds(2))
    }
}

extension ComputerUse_HelperProcessLauncher {
    struct NotSpawned: Error {}

    /// The processes a test's LaunchServices stand-in started, in order.
    final class Spawned: @unchecked Sendable {
        private let lock = NSLock()
        private var processes: [Process] = []

        func spawn(_ executable: URL, _ arguments: [String]) throws -> pid_t {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            try process.run()
            lock.withLock { processes.append(process) }
            return process.processIdentifier
        }

        var pids: [pid_t] { lock.withLock { processes.map(\.processIdentifier) } }

        func isRunning(_ pid: pid_t) -> Bool {
            lock.withLock { processes.first { $0.processIdentifier == pid }?.isRunning ?? false }
        }

        func first(within limit: Duration) async throws -> pid_t {
            try await next(after: nil, within: limit)
        }

        func next(after previous: pid_t?, within limit: Duration) async throws -> pid_t {
            let deadline = ContinuousClock.now.advanced(by: limit)
            while ContinuousClock.now < deadline {
                if let pid = pids.first(where: { $0 != previous }) { return pid }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw NotSpawned()
        }

        func exits(_ pid: pid_t, within limit: Duration) async throws -> Bool {
            let deadline = ContinuousClock.now.advanced(by: limit)
            while isRunning(pid) {
                guard ContinuousClock.now < deadline else { return false }
                try await Task.sleep(for: .milliseconds(20))
            }
            return true
        }

        func killAll() {
            lock.withLock { processes.filter(\.isRunning).forEach { kill($0.processIdentifier, SIGKILL) } }
        }
    }
}
