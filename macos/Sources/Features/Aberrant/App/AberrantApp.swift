import AppKit
import os
import AberrantCore
import AberrantUI
import SwiftUI

@MainActor
final class AberrantApp {
    private static let logger = Logger(subsystem: "aberrant", category: "app")
    private static var app: AberrantApp?
    static let ownsLaunch = ProcessInfo.processInfo.environment["ABERRANT_DISABLE"] != "1"

    private let controller: AberrantWindowController
    private let composition: Composition
    private let menu: AberrantMenu
    private let configWatcher: ConfigFileWatcher
    private var configObserver: NSObjectProtocol?
    private var control: ControlHost?
    private let configDirectory: URL
    private var settingsWindow: NSWindow?

    static func start(_ ghostty: Ghostty.App) {
        BackgroundActivation.installIfBackgroundLaunch()
        guard ownsLaunch, app == nil, ghostty.app != nil else { return }
        app = AberrantApp(ghostty: ghostty)
    }

    static func shouldTerminate() -> NSApplication.TerminateReply? {
        app?.composition.close.shouldTerminate()
    }

    /// Toggles the new-tab popover when the aberrant window is key; false leaves ⌘T to Ghostty.
    static func newTab() -> Bool {
        guard let app, NSApp.keyWindow === app.controller.window else { return false }
        app.composition.toggleNewTab()
        return true
    }

    static func reopen() -> Bool {
        guard let app else { return false }
        app.controller.showWindow(nil)
        return true
    }

    /// False when aberrant does not own this launch, so the caller falls back to Ghostty's config file.
    static func showSettings() -> Bool {
        guard let app else { return false }
        if app.settingsWindow == nil {
            let permissions = PermissionsModel(center: app.composition.computerUse.permissions) { NSWorkspace.shared.open($0) }
            let root = AberrantSettingsView(configDirectory: app.configDirectory, permissions: permissions)
                .environment(\.chromeTheme, app.composition.theme.tokens.chrome)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "Settings"
            window.isReleasedWhenClosed = false
            window.center()
            app.settingsWindow = window
        }
        app.settingsWindow?.makeKeyAndOrderFront(nil)
        return true
    }

    static func stop() {
        app?.composition.saveWorkspace()
        app?.control?.stop()
        app = nil
    }

    private init(ghostty: Ghostty.App) {
        let paths = AberrantPaths()
        configDirectory = paths.config
        do {
            try ConfigLoader.createSettingsFileIfMissing(in: paths.config, defaultShortcuts: AberrantMenu.defaultShortcuts)
        } catch {
            Self.logger.error("Could not create the aberrant config: \(error.localizedDescription, privacy: .public)")
        }
        let tokens = TokenStore(harnessToken: ProcessInfo.processInfo.environment["ABERRANT_HARNESS_TOKEN"])
        let documents = DocumentHost()
        // The palette reads the composition, which needs the controller the palette goes into.
        var composed: Composition?
        let palette = AberrantPaletteHost(
            config: { composed?.store.config ?? AberrantConfig() },
            chrome: { composed?.theme.tokens.chrome ?? deriveChrome(from: .oldestHouse) },
            perform: { composed?.perform($0) }
        )
        let controller = AberrantWindowController(
            ghostty, environment: SurfaceEnvironment(socket: paths.socket, tokens: tokens), contentSlot: documents,
            palette: palette
        )
        palette.window = controller.window
        let composition = Composition(
            ghostty: ghostty, controller: controller, documents: documents, theme: ThemeObserver(ghostty.config),
            tokens: tokens, configDirectory: paths.config
        )
        composed = composition
        self.controller = controller
        self.composition = composition
        controller.showWindow(nil)
        menu = AberrantMenu(ghosttyConfig: ghostty.config, configDirectory: paths.config) { composition.perform($0) }
        configWatcher = ConfigFileWatcher(
            directory: paths.config, files: [ConfigLoader.settingsFileName, ConfigLoader.projectsFileName]
        ) { ghostty.reloadConfig() }
        configObserver = NotificationCenter.default.addObserver(
            forName: .ghosttyConfigDidChange, object: nil, queue: .main
        ) { [weak composition] notification in
            guard notification.object == nil else { return }
            MainActor.assumeIsolated { composition?.reloadConfig() }
        }

        let debug = DebugMethods(
            snapshot: { await composition.debugSnapshot() },
            perform: { action, target in
                try await MainActor.run {
                    if let reply = documents.debugPerform(action: action, target: target) { return reply }
                    if action == "toggle-palette" {
                        controller.toggleCommandPalette(nil)
                        return .object(["aberrant": .bool(palette.isOpen), "upstream": .bool(controller.commandPaletteIsShowing)])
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

/// Calls `onChange` on the main queue when a watched file in `directory` is created, replaced or written. Editors
/// save by rename, which only the directory sees, and in place, which only the file sees.
@MainActor
private final class ConfigFileWatcher {
    private let files: [URL]
    private let onChange: () -> Void
    private var directory: DispatchSourceFileSystemObject?
    private var watched: [DispatchSourceFileSystemObject] = []

    init(directory folder: URL, files names: [String], onChange: @escaping () -> Void) {
        files = names.map { folder.appendingPathComponent($0) }
        self.onChange = onChange
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        directory = watch(folder, events: .write)
        watchFiles()
    }

    private func watchFiles() {
        watched.forEach { $0.cancel() }
        watched = files.compactMap { watch($0, events: [.write, .delete, .rename]) }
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
        watchFiles()
        onChange()
    }
}
