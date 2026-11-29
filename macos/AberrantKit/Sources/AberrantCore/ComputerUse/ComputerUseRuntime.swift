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

/// Process control for the computer-use helper. The app wires it to LaunchServices; tests stub it.
public protocol ComputerUseLaunching: Sendable {
    /// Runs a helper tool to completion and returns its standard output. Throws when it fails or overruns its deadline.
    @discardableResult func run(_ command: HelperCommand) async throws -> Data
    /// Opens the helper bundle once as a separate app and returns after that instance exits.
    func request(_ launch: HelperLaunch) async throws
    /// Returns once the helper serves `socket`, adopting a helper daemon that already does. Throws, and signals
    /// nothing, when another program holds the socket.
    func start(_ launch: HelperLaunch, socket: URL) async throws
    /// Stops every helper daemon serving `socket`.
    func stop(socket: URL) async throws
    /// True when a helper daemon accepts connections on `socket`.
    func isServing(socket: URL) async -> Bool
    /// Counts the helper's `mcp` proxies attached to `socket`. Throws when the process table cannot be read.
    func proxyCount(socket: URL) async throws -> Int
}

/// The only owner of the computer-use daemon. It starts the daemon on `ensure` and stops it once
/// the lifecycle policy's idle time passes with no proxy attached.
public actor ComputerUseRuntime: ComputerUseService {
    public static let cursorThemeID = "dev.aberrant.cursor.aberrant"
    /// `aberrant cua mcp` execs into the proxy, so the proxy processes, not the control calls, show who is attached.
    private static let proxyPollInterval: Duration = .seconds(10)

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

    /// Returns where a proxy connects once a daemon is serving the socket, starting one if needed.
    public func ensure() async throws -> CuaPaths {
        let firstClient = policy.connect(proxies) == .start
        if starting == nil {
            let needsDaemon = firstClient ? true : !(await launcher.isServing(socket: paths.socket))
            if needsDaemon, starting == nil { starting = Task { try await launch() } }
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
        ComputerUseStatus(running: await launcher.isServing(socket: paths.socket), paths: paths)
    }

    private func launch() async throws {
        await stopping?.value
        let contents = paths.helperBundle.appendingPathComponent("Contents")
        let theme = contents.appendingPathComponent("Resources/aberrant.cua-theme")
        try await launcher.run(HelperCommand(
            executable: contents.appendingPathComponent("MacOS/cua-cursor-theme"),
            arguments: ["install", theme.path]
        ))
        // Settings owns the permission flow. Without the flag, a daemon missing a grant shows its own panel and does not serve.
        try await launcher.start(HelperLaunch(
            bundle: paths.helperBundle,
            arguments: [
                "serve", "--socket", paths.socket.path, "--cursor-theme", Self.cursorThemeID, "--no-permissions-gate",
            ]
        ), socket: paths.socket)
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
        let task = Task { _ = try? await launcher.stop(socket: paths.socket) }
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

    public func agentsAttached() async -> Bool {
        (try? await launcher.proxyCount(socket: paths.socket)).map { $0 > 0 } ?? false
    }

    /// A new helper instance answers, because macOS can keep a stale Screen Recording answer in a process that already
    /// asked, and because the serving daemon belongs to the agents using it.
    private func readFreshGrants() async throws -> HelperGrants {
        let id = try helperBundleID()
        let socket = paths.grantsSocket
        // A reader left by a crashed Aberrant is as stale as the serving daemon.
        try await launcher.stop(socket: socket)
        try await launcher.start(HelperLaunch(
            bundle: paths.helperBundle,
            arguments: ["serve", "--socket", socket.path, "--no-permissions-gate"]
        ), socket: socket)
        let output: Data
        do {
            output = try await launcher.run(HelperCommand(
                executable: paths.executable,
                arguments: ["call", "check_permissions", #"{"prompt":false}"#, "--socket", socket.path]
            ))
        } catch {
            try? await launcher.stop(socket: socket)
            throw error
        }
        try await launcher.stop(socket: socket)
        return try HelperGrants(checkPermissionsOutput: output, helperBundleID: id)
    }

    private func helperBundleID() throws -> String {
        guard let id = Bundle(url: paths.helperBundle)?.bundleIdentifier else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: paths.helperBundle.path])
        }
        return id
    }
}
