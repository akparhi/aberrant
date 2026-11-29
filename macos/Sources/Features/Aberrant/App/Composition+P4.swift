import AppKit
import os
import AberrantCore

/// The computer-use helper's one runtime, and what Settings › Permissions reads and requests through it.
struct ComputerUseHelper {
    let launcher: HelperProcessLauncher
    let runtime: ComputerUseRuntime
    let permissions: PermissionCenter

    init() {
        let paths = CuaPaths(applicationsDirectory: AberrantPaths().applications)
        launcher = HelperProcessLauncher(paths: paths, open: Self.openNewInstance)
        runtime = ComputerUseRuntime(paths: paths, launcher: launcher)
        permissions = PermissionCenter(helper: runtime, host: HostPermissions())
    }

    private static let logger = Logger(subsystem: "aberrant", category: "computer-use")

    /// What `open -n -g` does. A separate instance, opened in the background, is its own responsible process for TCC.
    /// LaunchServices answers once the app checks in or exits, and after 30 s for one that never checks in.
    private static func openNewInstance(
        _ launch: HelperLaunch, _ done: @escaping @Sendable (Result<pid_t?, any Error>) -> Void
    ) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.arguments = launch.arguments
        NSWorkspace.shared.openApplication(at: launch.bundle, configuration: configuration) { app, error in
            if let error {
                logger.error("Could not open \(launch.bundle.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return done(.failure(error))
            }
            // -1 once the instance has exited.
            done(.success(app.map(\.processIdentifier).flatMap { $0 > 0 ? $0 : nil }))
        }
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
