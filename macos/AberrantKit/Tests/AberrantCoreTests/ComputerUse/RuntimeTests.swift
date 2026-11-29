import Foundation
import AberrantCore
import Testing

@Suite("ComputerUse.Runtime") struct ComputerUse_Runtime {
    static let paths = CuaPaths(
        applicationsDirectory: URL(fileURLWithPath: "/Applications"),
        temporaryDirectory: URL(fileURLWithPath: "/private/var/tmp"),
        userID: 501
    )
    static let bundle = "/Applications/Aberrant Computer Use.app"
    static let installTheme = HelperCommand(
        executable: URL(fileURLWithPath: "\(bundle)/Contents/MacOS/cua-cursor-theme"),
        arguments: ["install", "\(bundle)/Contents/Resources/aberrant.cua-theme"]
    )
    static let serve = HelperLaunch(
        bundle: URL(fileURLWithPath: bundle, isDirectory: true),
        arguments: [
            "serve", "--socket", "/private/var/tmp/aberrant-cua-501/cua.sock",
            "--cursor-theme", "dev.aberrant.cursor.aberrant", "--no-permissions-gate",
        ]
    )

    static func runtime(_ helper: StubHelper, _ clock: ManualClock) -> ComputerUseRuntime {
        ComputerUseRuntime(paths: paths, launcher: helper, now: { clock.now }, sleep: clock.sleep)
    }

    @Test func startsOneDaemonForTwoRequestsAndStopsItAfterTheIdleTime() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock, proxiesPerPoll: [2])
        let runtime = Self.runtime(helper, clock)
        let start = clock.now

        #expect(try await runtime.ensure().socket.path == "/private/var/tmp/aberrant-cua-501/cua.sock")
        _ = try await runtime.ensure()
        #expect(await helper.events == [.run(Self.installTheme), .start(Self.serve)])
        #expect(await runtime.status().running)

        for _ in 1...8 { try await clock.firePoll() }

        // Two proxies at the 10 s poll, none from the 20 s poll, so 60 s of idle ends at 80 s.
        #expect(await helper.nextStop() == start.advanced(by: .seconds(80)))
        #expect(await helper.events == [.run(Self.installTheme), .start(Self.serve), .stop])
        #expect(await !runtime.status().running)
    }

    @Test func proxyReturningWithinTheIdleTimeKeepsTheDaemon() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock, proxiesPerPoll: [0, 0, 0, 0, 0, 0, 1])
        let runtime = Self.runtime(helper, clock)
        let start = clock.now

        _ = try await runtime.ensure()
        for _ in 1...14 { try await clock.firePoll() }

        // Idle from 10 s, back at 70 s just before the stop was due, idle again from 80 s.
        #expect(await helper.nextStop() == start.advanced(by: .seconds(140)))
        #expect(await helper.events.filter { $0 == .stop }.count == 1)
    }

    @Test func concurrentFirstRequestsShareOneStart() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock)
        let runtime = Self.runtime(helper, clock)

        async let first = runtime.ensure()
        async let second = runtime.ensure()
        _ = try await (first, second)

        #expect(await helper.events == [.run(Self.installTheme), .start(Self.serve)])
    }

    @Test func failedStartIsRetriedByTheNextRequest() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock, failingStarts: 1)
        let runtime = Self.runtime(helper, clock)

        await #expect(throws: StubHelper.Failure.self) { try await runtime.ensure() }
        _ = try await runtime.ensure()

        let starts = await helper.events.filter { $0 == .start(Self.serve) }
        #expect(starts.count == 2)
        #expect(await helper.isRunning)
    }

    @Test func exitedDaemonIsRestartedByTheNextRequest() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock)
        let runtime = Self.runtime(helper, clock)

        _ = try await runtime.ensure()
        await helper.crash()
        _ = try await runtime.ensure()

        let theme = Self.installTheme
        let serve = Self.serve
        #expect(await helper.events == [.run(theme), .start(serve), .run(theme), .start(serve)])
    }
}

extension ComputerUse_Runtime {
    struct NoPendingPoll: Error {}

    final class ManualClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current = ContinuousClock.now
        private var sleepers: [(deadline: ContinuousClock.Instant, wake: CheckedContinuation<Void, Never>)] = []

        var now: ContinuousClock.Instant { lock.withLock { current } }

        func sleep(until deadline: ContinuousClock.Instant) async {
            await withCheckedContinuation { wake in
                lock.withLock { sleepers.append((deadline, wake)) }
            }
        }

        /// Waits for the runtime's next poll to be scheduled, moves time to it and runs it.
        func firePoll() async throws {
            // Generous real-time bound so a runtime that never schedules a poll fails instead of hanging.
            for _ in 0..<5_000 {
                let next: (deadline: ContinuousClock.Instant, wake: CheckedContinuation<Void, Never>)? = lock.withLock {
                    guard !sleepers.isEmpty else { return nil }
                    let first = sleepers.removeFirst()
                    current = max(current, first.deadline)
                    return first
                }
                if let next { return next.wake.resume() }
                try await Task.sleep(for: .milliseconds(1))
            }
            throw NoPendingPoll()
        }
    }

    actor StubHelper: ComputerUseLaunching {
        enum Event: Equatable { case run(HelperCommand), start(HelperLaunch), open(HelperLaunch), stop }
        struct Failure: Error {}

        private let clock: ManualClock
        private var failingStarts: Int
        private var proxiesPerPoll: [Int]
        /// What each `call` prints, in order.
        private var outputs: [Data]
        private(set) var events: [Event] = []
        private(set) var isRunning = false
        private let stops: AsyncStream<ContinuousClock.Instant>
        private let stopped: AsyncStream<ContinuousClock.Instant>.Continuation

        init(clock: ManualClock, running: Bool = false, failingStarts: Int = 0, proxiesPerPoll: [Int] = [], outputs: [Data] = []) {
            self.clock = clock
            isRunning = running
            self.failingStarts = failingStarts
            self.proxiesPerPoll = proxiesPerPoll
            self.outputs = outputs
            (stops, stopped) = AsyncStream.makeStream()
        }

        func run(_ command: HelperCommand) -> Data {
            events.append(.run(command))
            return command.arguments.first == "call" ? outputs.removeFirst() : Data()
        }

        func open(_ launch: HelperLaunch) { events.append(.open(launch)) }

        func start(_ launch: HelperLaunch) throws {
            events.append(.start(launch))
            if failingStarts > 0 {
                failingStarts -= 1
                throw Failure()
            }
            isRunning = true
        }

        func stop() {
            events.append(.stop)
            isRunning = false
            stopped.yield(clock.now)
        }

        func proxyCount(socket: URL) -> Int {
            precondition(socket == ComputerUse_Runtime.paths.socket)
            return proxiesPerPoll.isEmpty ? 0 : proxiesPerPoll.removeFirst()
        }

        func crash() { isRunning = false }

        func nextStop() async -> ContinuousClock.Instant? {
            var iterator = stops.makeAsyncIterator()
            return await iterator.next()
        }
    }
}
