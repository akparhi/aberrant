import Foundation

public struct HelperCommand: Equatable, Sendable {
    public let executable: URL
    public let arguments: [String]

    public init(executable: URL, arguments: [String]) {
        self.executable = executable
        self.arguments = arguments
    }
}

/// The helper bundle opened as an app, so macOS treats the helper, not Aberrant, as the process using its grants.
public struct HelperLaunch: Equatable, Sendable {
    public let bundle: URL
    public let arguments: [String]

    public init(bundle: URL, arguments: [String]) {
        self.bundle = bundle
        self.arguments = arguments
    }
}

/// The daemon serving a socket.
public struct ServingHelper: Equatable, Sendable {
    /// Pid and start time, which name one process even after macOS reuses the pid.
    public struct ID: Hashable, Sendable {
        public let pid: pid_t
        public let started: UInt64

        public init(pid: pid_t, started: UInt64) {
            self.pid = pid
            self.started = started
        }
    }

    public let id: ID
    /// False when the helper was upgraded in place after this daemon started, so it still runs the old build.
    public let isCurrentBuild: Bool

    public init(id: ID, isCurrentBuild: Bool) {
        self.id = id
        self.isCurrentBuild = isCurrentBuild
    }
}

/// Process control for the computer-use helper. `HelperProcessLauncher` implements it; tests stub it.
public protocol ComputerUseLaunching: Sendable {
    /// Runs a helper tool to completion and returns its standard output. Throws when it fails, killing it when it
    /// still runs at `deadline`.
    @discardableResult func run(_ command: HelperCommand, by deadline: ContinuousClock.Instant) async throws -> Data
    /// Opens the helper bundle once as a separate app and returns after that instance exits.
    func request(_ launch: HelperLaunch) async throws
    /// Returns once the installed helper build serves `socket`, adopting a daemon of that build that already does.
    /// Gives up at `deadline` and stops what it opened soon after. Throws, and signals nothing, when another program
    /// holds the socket.
    func start(_ launch: HelperLaunch, socket: URL, by deadline: ContinuousClock.Instant) async throws
    /// Stops every helper daemon serving `socket` with SIGTERM, then SIGKILL for any still running at `deadline`.
    /// Throws when one outlives SIGKILL.
    func stop(socket: URL, by deadline: ContinuousClock.Instant) async throws
    /// The helper daemon accepting connections on `socket`, nil when none does.
    func serving(socket: URL) async -> ServingHelper?
    /// Counts the helper's `mcp` proxies attached to `socket`. Throws when the process table cannot be read.
    func proxyCount(socket: URL) async throws -> Int
}

/// The only owner of the computer-use daemon. It starts the daemon on `ensure` and stops it once
/// the lifecycle policy's idle time passes with no proxy attached.
public actor ComputerUseRuntime: ComputerUseService {
    public static let cursorThemeID = "dev.aberrant.cursor.aberrant"
    /// `aberrant cua mcp` execs into the proxy, so the proxy processes, not the control calls, show who is attached.
    private static let proxyPollInterval: Duration = .seconds(10)
    private static let stopGrace: Duration = .seconds(5)
    /// How long Settings waits for a fresh helper to answer a grants read.
    private static let readTimeout: Duration = .seconds(10)

    private let paths: CuaPaths
    private let launcher: any ComputerUseLaunching
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void
    /// The policy's one client, standing for "at least one proxy is attached or about to be". A sample with no proxy
    /// only starts the idle time, so an `ensure` is never followed by a stop before a full idle period passes.
    private let proxies = UUID()
    private var policy = HelperLifecyclePolicy()
    private var starting: Task<Void, any Error>?
    private var stopping: Task<Void, Never>?
    private var watcher: Task<Void, Never>?
    private var readingGrants: Task<HelperGrants, any Error>?
    private var lastGrants: HelperGrants?
    /// The daemon that was serving when a read first showed a grant arrive. macOS may keep its old answer.
    private var missesGrant: ServingHelper.ID?

    public init(
        paths: CuaPaths = CuaPaths(),
        launcher: any ComputerUseLaunching,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
            try await Task.sleep(until: $0, clock: .continuous)
        }
    ) {
        self.paths = paths
        self.launcher = launcher
        self.now = now
        self.sleep = sleep
    }

    /// Returns where a proxy connects once a daemon is serving the socket, starting one if needed. A start that is
    /// still short of serving at `deadline` gives up and throws.
    public func ensure(by deadline: ContinuousClock.Instant) async throws -> CuaPaths {
        let firstClient = policy.connect(proxies) == .start
        if starting == nil {
            let needsLaunch = await needsLaunch(firstClient: firstClient)
            if needsLaunch, starting == nil { starting = Task { try await launch(by: deadline) } }
        }
        if let task = starting {
            do {
                try await task.value
            } catch {
                if starting == task {
                    starting = nil
                    policy = HelperLifecyclePolicy()
                    watcher?.cancel()
                    watcher = nil
                }
                throw error
            }
            if starting == task { starting = nil }
        }
        if watcher == nil { watcher = Task { await watchProxies() } }
        return paths
    }

    public func status() async -> ComputerUseStatus {
        ComputerUseStatus(running: await launcher.serving(socket: paths.socket) != nil, paths: paths)
    }

    /// An outdated daemon keeps serving the agents using it, and the next agent replaces it once none is.
    private func needsLaunch(firstClient: Bool) async -> Bool {
        guard let serving = await launcher.serving(socket: paths.socket) else { return true }
        guard isOutdated(serving) else { return firstClient }
        return (try? await launcher.proxyCount(socket: paths.socket)) == 0
    }

    /// True for a daemon that may lack a grant macOS has since given, or that runs a build since replaced.
    private func isOutdated(_ serving: ServingHelper) -> Bool {
        !serving.isCurrentBuild || serving.id == missesGrant
    }

    private func launch(by deadline: ContinuousClock.Instant) async throws {
        while stopping != nil {
            guard ContinuousClock.now < deadline else { throw HelperProcessLauncher.Failure.timedOut }
            try await Task.sleep(for: .milliseconds(50))
        }
        if let serving = await launcher.serving(socket: paths.socket), isOutdated(serving) {
            try await launcher.stop(socket: paths.socket, by: min(deadline, .now.advanced(by: HelperProcessLauncher.abandonGrace)))
        }
        let contents = paths.helperBundle.appendingPathComponent("Contents")
        let theme = contents.appendingPathComponent("Resources/aberrant.cua-theme")
        try await launcher.run(HelperCommand(
            executable: contents.appendingPathComponent("MacOS/cua-cursor-theme"),
            arguments: ["install", theme.path]
        ), by: deadline)
        // Settings owns the permission flow. Without the flag, a daemon missing a grant shows its own panel and does not serve.
        // The existing-profile grant lets agents attach to the user’s running Chrome profiles; Chrome still asks per connection.
        try await launcher.start(HelperLaunch(
            bundle: paths.helperBundle,
            arguments: [
                "serve", "--socket", paths.socket.path, "--cursor-theme", Self.cursorThemeID, "--no-permissions-gate",
                "--grant", "existing-profile",
            ]
        ), socket: paths.socket, by: deadline)
    }

    private func watchProxies() async {
        while !Task.isCancelled {
            try? await sleep(now().advanced(by: Self.proxyPollInterval))
            guard !Task.isCancelled else { return }
            // An unreadable process table says nothing about who is attached.
            guard let count = try? await launcher.proxyCount(socket: paths.socket) else { continue }
            if count > 0 {
                _ = policy.connect(proxies)
            } else {
                policy.disconnect(proxies, at: now())
            }
            _ = try? await starting?.value
            guard policy.stopIfIdle(at: now()) == .stop else { continue }
            watcher = nil
            await stopDaemon()
            return
        }
    }

    private func stopDaemon() async {
        let task = Task { _ = try? await launcher.stop(socket: paths.socket, by: .now.advanced(by: Self.stopGrace)) }
        stopping = task
        await task.value
        if stopping == task { stopping = nil }
    }
}

extension ComputerUseRuntime: HelperPermissionAccess {
    /// Joins a read already in flight, because both would use the one reader socket.
    public func grants() async throws -> HelperGrants {
        if let readingGrants { return try await readingGrants.value }
        let task = Task { try await readFreshGrants() }
        readingGrants = task
        defer { if readingGrants == task { readingGrants = nil } }
        return try await task.value
    }

    public func requestGrant(_ permission: HelperPermission) async throws {
        // The pinned helper asks only for its first missing grant, so ask only while that is the clicked one.
        let grants = try await grants()
        guard HelperPermission.allCases.first(where: { !grants[$0] }) == permission else { return }
        try await launcher.request(HelperLaunch(bundle: paths.helperBundle, arguments: [HelperProcessTable.requestFlag]))
    }

    public func helperNeedsRestart() async -> Bool {
        guard let serving = await launcher.serving(socket: paths.socket) else { return false }
        return isOutdated(serving)
    }

    /// A new helper instance answers, because macOS can keep a stale Screen Recording answer in a process that already
    /// asked, and because the serving daemon belongs to the agents using it.
    private func readFreshGrants() async throws -> HelperGrants {
        let id = try helperBundleID()
        let socket = paths.grantsSocket
        let deadline = ContinuousClock.now.advanced(by: Self.readTimeout)
        // A reader left by a crashed Aberrant is as stale as the serving daemon.
        try await launcher.stop(socket: socket, by: .now.advanced(by: Self.stopGrace))
        let output: Data
        do {
            try await launcher.start(HelperLaunch(
                bundle: paths.helperBundle,
                arguments: ["serve", "--socket", socket.path, "--no-permissions-gate"]
            ), socket: socket, by: deadline)
            output = try await launcher.run(HelperCommand(
                executable: paths.executable,
                arguments: ["call", "check_permissions", #"{"prompt":false}"#, "--socket", socket.path]
            ), by: deadline)
        } catch {
            try? await launcher.stop(socket: socket, by: .now.advanced(by: Self.stopGrace))
            throw error
        }
        try await launcher.stop(socket: socket, by: .now.advanced(by: Self.stopGrace))
        let grants = try HelperGrants(checkPermissionsOutput: output, helperBundleID: id)
        if let lastGrants, HelperPermission.allCases.contains(where: { grants[$0] && !lastGrants[$0] }) {
            missesGrant = await launcher.serving(socket: paths.socket)?.id
        }
        lastGrants = grants
        return grants
    }

    private func helperBundleID() throws -> String {
        guard let id = Bundle(url: paths.helperBundle)?.bundleIdentifier else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: paths.helperBundle.path])
        }
        return id
    }
}
