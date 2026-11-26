import AppKit
import os
import ResonantCore

@MainActor
final class ResonantApp {
    private static let logger = Logger(subsystem: "resonant", category: "app")
    private static var app: ResonantApp?
    static let ownsLaunch = ProcessInfo.processInfo.environment["RESONANT_DISABLE"] != "1"

    private let controller: ResonantWindowController
    private var control: ControlHost?

    static func start(_ ghostty: Ghostty.App) {
        guard ownsLaunch, app == nil, ghostty.app != nil else { return }
        app = ResonantApp(ghostty: ghostty)
    }

    static func shouldTerminate() -> NSApplication.TerminateReply? {
        // The stub owns no surfaces or documents; let Ghostty decide for any stock windows.
        nil
    }

    static func reopen() -> Bool {
        guard let app else { return false }
        app.controller.showWindow(nil)
        return true
    }

    static func stop() {
        app?.control?.stop()
        app = nil
    }

    private init(ghostty: Ghostty.App) {
        let controller = ResonantWindowController(ghostty)
        self.controller = controller
        controller.showWindow(nil)

        let debug = DebugMethods(
            snapshot: { await controller.debugSnapshot() },
            perform: { action, target in try await controller.debugPerform(action: action, target: target) },
            capture: { throw JSONRPC.RPCError(code: .unavailable) },
            counters: { await controller.debugCounters() }
        )
        do {
            control = try ControlHost(
                paths: ResonantPaths(),
                harnessToken: ProcessInfo.processInfo.environment["RESONANT_HARNESS_TOKEN"],
                debug: debug
            )
        } catch {
            Self.logger.error("Could not start the control socket: \(error.localizedDescription, privacy: .public)")
        }
    }
}
