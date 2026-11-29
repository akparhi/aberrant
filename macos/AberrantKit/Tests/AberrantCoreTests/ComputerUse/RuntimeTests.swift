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
    static let socket = URL(fileURLWithPath: "/private/var/tmp/aberrant-cua-501/cua.sock")
    static let serve = StubHelper.Event.start(HelperLaunch(
        bundle: URL(fileURLWithPath: bundle, isDirectory: true),
        arguments: [
            "serve", "--socket", socket.path, "--cursor-theme", "dev.aberrant.cursor.aberrant", "--no-permissions-gate",
            "--grant", "existing-profile",
        ]
    ), socket: socket)
    static let stop = StubHelper.Event.stop(socket)

    static func runtime(_ helper: StubHelper, _ clock: ManualClock) -> ComputerUseRuntime {
        ComputerUseRuntime(paths: paths, launcher: helper, now: { clock.now }, sleep: clock.sleep)
    }

    @Test func startsOneDaemonForTwoRequestsAndStopsItAfterTheIdleTime() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock, proxiesPerPoll: [2])
        let runtime = Self.runtime(helper, clock)
        let start = clock.now

        #expect(try await runtime.ensure().socket == Self.socket)
        _ = try await runtime.ensure()
        #expect(await helper.events == [.run(Self.installTheme), Self.serve])
        #expect(await runtime.status().running)

        for _ in 1...8 { try await clock.firePoll() }

        // Two proxies at the 10 s poll, none from the 20 s poll, so 60 s of idle ends at 80 s.
        #expect(await helper.nextStop() == start.advanced(by: .seconds(80)))
        #expect(await helper.events == [.run(Self.installTheme), Self.serve, Self.stop])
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
        #expect(await helper.events.filter { $0 == Self.stop }.count == 1)
    }

    @Test func anAgentAdmittedDuringAProxySampleKeepsTheDaemonForTheIdleTime() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock)
        let runtime = Self.runtime(helper, clock)

        _ = try await runtime.ensure()
        await helper.holdNextSample()
        try await clock.firePoll()
        for _ in 0..<5_000 where await !helper.isHoldingSample { try await Task.sleep(for: .milliseconds(1)) }
        try #require(await helper.isHoldingSample)

        // A second agent's `ensure` returns while the sample that will find no proxy is still in flight.
        let admitted = clock.now
        _ = try await runtime.ensure()
        await helper.releaseSample(proxies: 0)
        for _ in 1...6 { try await clock.firePoll() }

        let stopped = try #require(await helper.nextStop())
        #expect(stopped >= admitted.advanced(by: .seconds(60)))
    }

    @Test func anUnreadableProcessTableNeverCountsAsIdle() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock, unreadableTable: true)
        let runtime = Self.runtime(helper, clock)

        _ = try await runtime.ensure()
        for _ in 1...12 { try await clock.firePoll() }

        #expect(await !helper.events.contains(Self.stop))
        #expect(await runtime.status().running)
    }

    @Test func concurrentFirstRequestsShareOneStart() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock)
        let runtime = Self.runtime(helper, clock)

        async let first = runtime.ensure()
        async let second = runtime.ensure()
        _ = try await (first, second)

        #expect(await helper.events == [.run(Self.installTheme), Self.serve])
    }

    @Test func failedStartIsRetriedByTheNextRequest() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock, failingStarts: 1)
        let runtime = Self.runtime(helper, clock)

        await #expect(throws: StubHelper.Failure.self) { try await runtime.ensure() }
        _ = try await runtime.ensure()

        #expect(await helper.events.filter { $0 == Self.serve }.count == 2)
        #expect(await runtime.status().running)
    }

    @Test func exitedDaemonIsRestartedByTheNextRequest() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock)
        let runtime = Self.runtime(helper, clock)

        _ = try await runtime.ensure()
        await helper.crash(Self.socket)
        _ = try await runtime.ensure()

        let theme = StubHelper.Event.run(Self.installTheme)
        #expect(await helper.events == [theme, Self.serve, theme, Self.serve])
    }

    @Test func everyStepOfAStartGetsTheCallersDeadline() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock)
        let deadline = ContinuousClock.now.advanced(by: .seconds(7))
        _ = try await Self.runtime(helper, clock).ensure(by: deadline)
        #expect(await helper.deadlines == [deadline, deadline])
    }

    @Test func aDaemonUpgradedInPlaceServesItsAgentsAndIsReplacedOnceTheyLeave() async throws {
        let clock = ManualClock()
        let helper = StubHelper(clock: clock)
        let runtime = Self.runtime(helper, clock)
        _ = try await runtime.ensure()
        let old = try #require(await helper.serving(socket: Self.socket))
        await helper.upgradeInPlace(Self.socket)

        await helper.attach(proxies: 1)
        _ = try await runtime.ensure()
        #expect(await helper.serving(socket: Self.socket)?.id == old.id)
        #expect(await runtime.helperNeedsRestart())

        await helper.attach(proxies: 0)
        _ = try await runtime.ensure()
        let theme = StubHelper.Event.run(Self.installTheme)
        #expect(await helper.events == [theme, Self.serve, Self.stop, theme, Self.serve])
        #expect(await helper.serving(socket: Self.socket)?.id != old.id)
        #expect(await !runtime.helperNeedsRestart())
    }
}

extension ComputerUseRuntime {
    /// What `cua.ensure` gives it.
    func ensure() async throws -> CuaPaths {
        try await ensure(by: .now.advanced(by: CuaMethods.ensureBudget))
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
        enum Event: Equatable { case run(HelperCommand), start(HelperLaunch, socket: URL), request(HelperLaunch), stop(URL) }
        struct Failure: Error {}

        private let clock: ManualClock
        private var failingStarts: Int
        private var proxiesPerPoll: [Int]
        private let unreadableTable: Bool
        /// What each `call` prints, in order.
        private var outputs: [Data]
        private(set) var events: [Event] = []
        private var serving: [URL: ServingHelper] = [:]
        private var launched: Int32 = 0
        private var attachedProxies = 0
        /// Each deadline `run` and `start` got, in order.
        private(set) var deadlines: [ContinuousClock.Instant] = []
        private var holdsNextSample = false
        private var heldSample: CheckedContinuation<Int, Never>?
        private let stops: AsyncStream<ContinuousClock.Instant>
        private let stopped: AsyncStream<ContinuousClock.Instant>.Continuation

        init(
            clock: ManualClock, serving: Set<URL> = [], failingStarts: Int = 0, proxiesPerPoll: [Int] = [],
            unreadableTable: Bool = false, outputs: [Data] = []
        ) {
            self.clock = clock
            self.failingStarts = failingStarts
            self.proxiesPerPoll = proxiesPerPoll
            self.unreadableTable = unreadableTable
            self.outputs = outputs
            (stops, stopped) = AsyncStream.makeStream()
            for (index, socket) in serving.enumerated() {
                self.serving[socket] = ServingHelper(id: .init(pid: 900 + Int32(index), started: 0), isCurrentBuild: true)
            }
        }

        private func nextInstance() -> ServingHelper {
            launched += 1
            return ServingHelper(id: .init(pid: 1000 + launched, started: 0), isCurrentBuild: true)
        }

        func run(_ command: HelperCommand, by deadline: ContinuousClock.Instant) throws -> Data {
            events.append(.run(command))
            deadlines.append(deadline)
            guard command.arguments.first == "call" else { return Data() }
            guard !outputs.isEmpty else { throw Failure() }
            return outputs.removeFirst()
        }

        func request(_ launch: HelperLaunch) { events.append(.request(launch)) }

        func start(_ launch: HelperLaunch, socket: URL, by deadline: ContinuousClock.Instant) throws {
            events.append(.start(launch, socket: socket))
            deadlines.append(deadline)
            if failingStarts > 0 {
                failingStarts -= 1
                throw Failure()
            }
            if serving[socket]?.isCurrentBuild != true { serving[socket] = nextInstance() }
        }

        func stop(socket: URL, by deadline: ContinuousClock.Instant) {
            events.append(.stop(socket))
            serving[socket] = nil
            stopped.yield(clock.now)
        }

        func serving(socket: URL) -> ServingHelper? { serving[socket] }

        func proxyCount(socket: URL) async throws -> Int {
            if unreadableTable { throw Failure() }
            if holdsNextSample {
                holdsNextSample = false
                return await withCheckedContinuation { heldSample = $0 }
            }
            return proxiesPerPoll.isEmpty ? attachedProxies : proxiesPerPoll.removeFirst()
        }

        /// The next proxy sample waits for `releaseSample`, so a test can act while the runtime is mid-sample.
        func holdNextSample() { holdsNextSample = true }
        var isHoldingSample: Bool { heldSample != nil }

        func releaseSample(proxies: Int) {
            heldSample?.resume(returning: proxies)
            heldSample = nil
        }

        func crash(_ socket: URL) { serving[socket] = nil }

        /// What `install.ts` does to a running daemon: the build it runs is no longer the installed one.
        func upgradeInPlace(_ socket: URL) {
            serving[socket] = serving[socket].map { ServingHelper(id: $0.id, isCurrentBuild: false) }
        }

        func attach(proxies: Int) { attachedProxies = proxies }

        func nextStop() async -> ContinuousClock.Instant? {
            var iterator = stops.makeAsyncIterator()
            return await iterator.next()
        }
    }
}
