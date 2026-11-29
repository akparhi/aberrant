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
    /// Runs a helper tool to completion and returns its standard output. Throws when it fails.
    @discardableResult func run(_ command: HelperCommand) async throws -> Data
    /// Opens the helper bundle as a separate app once and returns without waiting for it.
    func open(_ launch: HelperLaunch) async
    /// Returns once a daemon accepts connections on the socket, adopting one that already does.
    func start(_ launch: HelperLaunch) async throws
    func stop() async
    var isRunning: Bool { get async }
    /// Counts the helper's `mcp` proxies attached to `socket`.
    func proxyCount(socket: URL) async -> Int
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
    /// The policy's one client, standing for "at least one proxy is attached or about to be".
    private let proxies = UUID()
    private var policy = HelperLifecyclePolicy()
    private var starting: Task<Void, any Error>?
    private var stopping: Task<Void, Never>?
    private var watcher: Task<Void, Never>?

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
            let needsDaemon = firstClient ? true : !(await launcher.isRunning)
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
        ComputerUseStatus(running: await launcher.isRunning, paths: paths)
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
        ))
    }

    private func watchProxies() async {
        while !Task.isCancelled {
            try? await sleep(now().advanced(by: Self.proxyPollInterval))
            guard !Task.isCancelled else { return }
            if await launcher.proxyCount(socket: paths.socket) > 0 {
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
        let task = Task { await launcher.stop() }
        stopping = task
        await task.value
        if stopping == task { stopping = nil }
    }
}

extension ComputerUseRuntime: HelperPermissionAccess {
    public func grants() async throws -> HelperGrants {
        let id = try helperBundleID()
        let wasRunning = await launcher.isRunning
        var grants = try await readGrants(helperBundleID: id)
        // macOS answers a process's Screen Recording check once, so a daemon older than a new grant still reports it
        // missing. Restart only when no agent is using the daemon.
        let missing = !(grants.accessibility && grants.screenRecording)
        if wasRunning, missing, await launcher.proxyCount(socket: paths.socket) == 0 {
            await stopDaemon()
            grants = try await readGrants(helperBundleID: id)
        }
        return grants
    }

    public func requestGrant() async throws {
        _ = try helperBundleID()
        // The pinned cua-driver refuses check_permissions {"prompt":true} from every caller. This internal flag of the
        // same pin is the one path that raises the macOS dialog for the helper's own bundle.
        await launcher.open(HelperLaunch(bundle: paths.helperBundle, arguments: ["--cua-internal-permission-probe-request"]))
    }

    private func readGrants(helperBundleID: String) async throws -> HelperGrants {
        _ = try await ensure()
        let output = try await launcher.run(HelperCommand(
            executable: paths.executable,
            arguments: ["call", "check_permissions", #"{"prompt":false}"#, "--socket", paths.socket.path]
        ))
        return try HelperGrants(checkPermissionsOutput: output, helperBundleID: helperBundleID)
    }

    private func helperBundleID() throws -> String {
        guard let id = Bundle(url: paths.helperBundle)?.bundleIdentifier else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: paths.helperBundle.path])
        }
        return id
    }
}
