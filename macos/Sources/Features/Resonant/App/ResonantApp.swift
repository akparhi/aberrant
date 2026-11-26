import AppKit
import os
import ResonantCore

@MainActor
final class ResonantApp {
    private static let logger = Logger(subsystem: "resonant", category: "app")
    private static var app: ResonantApp?
    static let ownsLaunch = ProcessInfo.processInfo.environment["RESONANT_DISABLE"] != "1"

    private let controller: ResonantWindowController
    private let composition: Composition
    private let menu: ResonantMenu
    private let configWatcher: ConfigFileWatcher
    private var control: ControlHost?

    static func start(_ ghostty: Ghostty.App) {
        guard ownsLaunch, app == nil, ghostty.app != nil else { return }
        app = ResonantApp(ghostty: ghostty)
    }

    static func shouldTerminate() -> NSApplication.TerminateReply? {
        app?.composition.close.shouldTerminate()
    }

    static func reopen() -> Bool {
        guard let app else { return false }
        app.controller.showWindow(nil)
        return true
    }

    static func stop() {
        app?.composition.saveWorkspace()
        app?.control?.stop()
        app = nil
    }

    private init(ghostty: Ghostty.App) {
        let paths = ResonantPaths()
        let configFile = paths.config.appendingPathComponent("resonant.json")
        let tokens = TokenStore(harnessToken: ProcessInfo.processInfo.environment["RESONANT_HARNESS_TOKEN"])
        let documents = DocumentHost()
        // The palette reads the composition, which needs the controller the palette goes into.
        var composed: Composition?
        let palette = ResonantPaletteHost(
            config: { composed?.store.config ?? ResonantConfig() },
            chrome: { composed?.theme.tokens.chrome ?? deriveChrome(from: .oldestHouse) },
            perform: { composed?.perform($0) }
        )
        let controller = ResonantWindowController(
            ghostty, environment: SurfaceEnvironment(socket: paths.socket, tokens: tokens), contentSlot: documents,
            palette: palette
        )
        palette.window = controller.window
        let composition = Composition(
            ghostty: ghostty, controller: controller, documents: documents, theme: ThemeObserver(ghostty.config),
            tokens: tokens, configFile: configFile
        )
        composed = composition
        self.controller = controller
        self.composition = composition
        controller.showWindow(nil)
        menu = ResonantMenu(ghosttyConfig: ghostty.config, configFile: configFile) { composition.perform($0) }
        let menu = menu
        configWatcher = ConfigFileWatcher(file: configFile) {
            composition.reloadConfig()
            menu.rebuild(ghosttyConfig: ghostty.config)
        }

        let debug = DebugMethods(
            snapshot: { await composition.debugSnapshot() },
            perform: { action, target in
                try await MainActor.run {
                    if let reply = documents.debugPerform(action: action, target: target) { return reply }
                    if action == "toggle-palette" {
                        controller.toggleCommandPalette(nil)
                        return .object(["resonant": .bool(palette.isOpen), "upstream": .bool(controller.commandPaletteIsShowing)])
                    }
                    return try composition.debugPerform(action: action, target: target)
                }
            },
            capture: { throw JSONRPC.RPCError(code: .unavailable) },
            counters: { await controller.debugCounters() }
        )
        do {
            control = try ControlHost(
                paths: paths, tokens: tokens, handlers: composition.handlers.merging(debug.handlers) { $1 }
            )
        } catch {
            Self.logger.error("Could not start the control socket: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Calls `onChange` on the main queue when the config file is created, replaced or written. Editors save by
/// rename, which only the directory sees, and in place, which only the file sees.
@MainActor
private final class ConfigFileWatcher {
    private let file: URL
    private let onChange: () -> Void
    private var directory: DispatchSourceFileSystemObject?
    private var watched: DispatchSourceFileSystemObject?

    init(file: URL, onChange: @escaping () -> Void) {
        self.file = file
        self.onChange = onChange
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        directory = watch(folder, events: .write)
        watched = watch(file, events: [.write, .delete, .rename])
    }

    private func watch(_ url: URL, events: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.changed() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        return source
    }

    private func changed() {
        watched?.cancel()
        watched = watch(file, events: [.write, .delete, .rename])
        onChange()
    }
}
