import AppKit
import os
import ResonantCore
import ResonantUI
import SwiftUI

/// The single owner of the workspace state. Every change runs the reducer through `send`, which hands its
/// effects to the composition.
@MainActor
final class WorkspaceStore: ObservableObject {
    @Published private(set) var state: WorkspaceState
    @Published private(set) var config: ResonantConfig
    var onEffect: (Effect) -> Void = { _ in }

    init(config: ResonantConfig, theme: ThemePair) {
        self.config = config
        state = WorkspaceState(theme: theme)
        send(.configReloaded(config))
    }

    @discardableResult
    func send(_ command: WorkspaceCommand) -> [Effect] {
        if case .configReloaded(let config) = command { self.config = config }
        let effects = reduce(&state, command)
        for effect in effects { onEffect(effect) }
        return effects
    }

    func tab(_ id: TabID) -> ResonantCore.Tab? {
        state.tabs.values.lazy.flatMap { $0 }.first { $0.id == id }
    }
}

/// Wires the workspace store to the window, the menu, the theme and the control endpoint. Each later feature adds
/// its wiring in its own `Composition+<Feature>.swift`, called from `init`, so no two tasks edit this file.
@MainActor
final class Composition: ObservableObject {
    private static let logger = Logger(subsystem: "resonant", category: "composition")

    let store: WorkspaceStore
    let theme: ThemeObserver
    let tokens: TokenStore
    let controller: ResonantWindowController
    @Published private(set) var icons: [ProjectID: Image] = [:]

    /// Control handlers the features add before the control host starts; the host serves them all.
    var handlers: [ControlMethod: MethodRegistry.Handler] = [:]
    /// Effects the features act on beyond the tab lifecycle and the theme, such as `notify`.
    var effectObservers: [(Effect) -> Void] = []
    /// The right panel's content. P3-15p fills it.
    var panel = AnyView(EmptyView())

    private let configFile: URL
    private let host: PendingSessionHost
    private let iconStore = ProjectIconStore()
    private let themeSwitcher: ThemeSwitcher

    init(ghostty: Ghostty.App, controller: ResonantWindowController, theme: ThemeObserver, tokens: TokenStore,
         configFile: URL) {
        self.controller = controller
        self.theme = theme
        self.tokens = tokens
        self.configFile = configFile
        host = PendingSessionHost()
        themeSwitcher = ThemeSwitcher(ghostty: ghostty)
        let config = Self.loadConfig(configFile)
        let activeTheme = themeSwitcher.active(among: config.themes) ?? config.themes.first
        store = WorkspaceStore(config: config, theme: activeTheme ?? ThemePair(ghostty: "", claude: ""))
        store.onEffect = { [unowned self] in apply($0) }
        handlers = coreHandlers()

        wirePanel()
        wireP2()
        wireP3()
        wireP4()
        wireP5()
        wireP6()
        wireP6Adapters()

        installRootView(ghostty)
        loadIcons()
    }

    func debugSnapshot() -> DebugSnapshot {
        DebugSnapshot(workspace: store.state, materializedTabs: host.materializedTabs,
                      palette: theme.tokens.palette, chrome: theme.tokens.chrome)
    }

    /// Runs a menu, palette, toolbar or shortcut command against the selected project and tab.
    func perform(_ command: ResonantCommand) {
        let state = store.state
        let project = state.selectedProject
        let tabs = project.flatMap { state.tabs[$0] } ?? []
        let selected = project.flatMap { state.selectedTab[$0] }
        let selectedIndex = tabs.firstIndex { $0.id == selected }
        let projectIndex = state.projects.firstIndex { $0.id == project }

        switch command {
        case .newTerminal:
            newTerminal(launcher: nil)
        case .launch(let launcher):
            newTerminal(launcher: launcher)
        case .closeTab:
            if let selected { send(.closeTab(selected, discardEdits: false)) }
        case .closeOtherTabs:
            if let selected { send(.closeOtherTabs(selected)) }
        case .closeTabsToRight:
            if let selected { send(.closeTabsToRight(selected)) }
        case .nextTab:
            select(tabs, at: selectedIndex.map { $0 + 1 } ?? 0, wrapping: true) { .selectTab($0.id) }
        case .previousTab:
            select(tabs, at: selectedIndex.map { $0 - 1 } ?? 0, wrapping: true) { .selectTab($0.id) }
        case .selectTab(let position):
            select(tabs, at: position - 1, wrapping: false) { .selectTab($0.id) }
        case .nextProject:
            select(state.projects, at: projectIndex.map { $0 + 1 } ?? 0, wrapping: true) { .selectProject($0.id) }
        case .previousProject:
            select(state.projects, at: projectIndex.map { $0 - 1 } ?? 0, wrapping: true) { .selectProject($0.id) }
        case .selectProject(let position):
            select(state.projects, at: position - 1, wrapping: false) { .selectProject($0.id) }
        case .toggleSidebar:
            send(.toggleSidebar)
        case .togglePanel:
            if let project { send(.setPanelOpen(project, !(state.panels[project]?.isOpen ?? false))) }
        case .showFiles:
            showPanel(.files)
        case .showChanges:
            showPanel(.changes)
        case .cycleTheme:
            send(.cycleTheme)
        case .commandPalette:
            controller.toggleCommandPalette(nil)
        }
    }

    private func send(_ command: WorkspaceCommand) {
        store.send(command)
    }

    private func newTerminal(launcher: LauncherID?) {
        guard let project = store.state.selectedProject else { return }
        send(.newTab(project, .terminal(TerminalSession(launcher: launcher)), id: TabID(rawValue: UUID())))
    }

    private func select<Item>(_ items: [Item], at index: Int, wrapping: Bool, _ command: (Item) -> WorkspaceCommand) {
        guard !items.isEmpty else { return }
        let position = wrapping ? (index % items.count + items.count) % items.count : index
        guard items.indices.contains(position) else { return }
        send(command(items[position]))
    }

    private func showPanel(_ mode: UpperMode) {
        guard let project = store.state.selectedProject else { return }
        send(.setPanelOpen(project, true))
        send(.setUpperMode(project, mode))
    }

    private func apply(_ effect: Effect) {
        switch effect {
        case .materialize(let id):
            if let tab = store.tab(id) { host.create(tab) }
        case .show(let id):
            host.show(id)
        case .discard(let id):
            host.discard(id)
            Task { [tokens] in await tokens.revoke(id) }
        case .applyTheme(let theme):
            themeSwitcher.apply(theme)
        case .confirmDiscardEdits, .persist, .notify:
            // yagni: the close prompt (P1-09c), restore (P1-13b) and notifications (P2-17a) observe these.
            break
        }
        for observer in effectObservers { observer(effect) }
    }

    // MARK: Control

    /// The workspace's own methods. A tab-scoped call reaches only its own tab; the token resolves the scope.
    private func coreHandlers() -> [ControlMethod: MethodRegistry.Handler] {
        let send: @Sendable (WorkspaceCommand) async throws -> Void = { [store, tokens] command in
            let effects = await store.send(command)
            // Revoke before the call returns, so the closed tab's token is refused on the very next call.
            for case .discard(let tab) in effects { await tokens.revoke(tab) }
        }
        let project: @Sendable (TabID) async -> ProjectID? = { [store] tab in await store.tab(tab)?.project }
        let links: @Sendable (TabID) async -> [PullRequestLink] = { [store] tab in
            await MainActor.run { () -> [PullRequestLink] in
                guard case .terminal(let session) = store.tab(tab)?.content else { return [] }
                return session.pullRequests
            }
        }
        var handlers = WorkspaceMethods.handlers(send: send)
        handlers.merge(ThemeMethods.handlers(send: send)) { $1 }
        handlers.merge(TabsMethods.handlers(send: send)) { $1 }
        handlers.merge(StatusMethods.handlers(send: send)) { $1 }
        handlers.merge(FilesMethods.handlers(project: project, send: send)) { $1 }
        handlers.merge(PullRequestsMethods.handlers(send: send, links: links)) { $1 }
        let applyHook: @Sendable (HooksMethods.Delivery) async throws -> Void = { [store] delivery in
            await MainActor.run {
                guard let command = delivery.command(in: store.state) else { return }
                store.send(command)
            }
        }
        handlers.merge(HooksMethods.handlers(apply: applyHook)) { $1 }
        handlers.merge(NotifyMethods.handlers { effect in await self.apply(effect) }) { $1 }
        handlers.merge(UrlsMethods.handlers { url in
            await MainActor.run { _ = NSWorkspace.shared.open(url) }
        }) { $1 }
        return handlers
    }

    // MARK: Config and icons

    private static func loadConfig(_ file: URL) -> ResonantConfig {
        do {
            return try ConfigLoader.load(from: file)
        } catch {
            logger.error("Could not load \(file.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return ResonantConfig()
        }
    }

    func reloadConfig() {
        let config = Self.loadConfig(configFile)
        guard config != store.config else { return }
        send(.configReloaded(config))
        loadIcons()
    }

    private func loadIcons() {
        let projects = store.config.projects
        Task { [iconStore] in
            var icons: [ProjectID: Image] = [:]
            for project in projects {
                await iconStore.invalidate(project.id)
                let icon = await iconStore.icon(for: project.id, root: project.cwd, override: project.iconOverride)
                if case .image(let data) = icon, let image = NSImage(data: data) {
                    icons[project.id] = Image(nsImage: image)
                }
            }
            self.icons = icons
        }
    }

    // MARK: Window

    private func installRootView(_ ghostty: Ghostty.App) {
        guard let window = controller.window else { return }
        // VS-01: replaced by P1-08 (ResonantWindow draws layout B's titlebar and places the traffic lights).
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = NSHostingView(rootView: WorkspaceWindowView(
            ghostty: ghostty, controller: controller, store: store, theme: theme, composition: self
        ))
    }
}

private struct WorkspaceWindowView: View {
    let ghostty: Ghostty.App
    let controller: ResonantWindowController
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var theme: ThemeObserver
    @ObservedObject var composition: Composition

    var body: some View {
        WorkspaceRootView(
            state: store.state, config: store.config, projectIcons: composition.icons,
            dispatch: { store.send($0) }, onCommand: composition.perform,
            content: { content },
            panel: { composition.panel }
        )
        .environment(\.chromeTheme, theme.tokens.chrome)
        .ignoresSafeArea()
    }

    private var content: some View {
        ZStack {
            // One terminal view stays mounted; the host swaps the selected tab's tree into it.
            TerminalView(ghostty: ghostty, viewModel: controller, delegate: controller)
            if let selectedTab, !selectedTab.isTerminal {
                // VS-01: replaced by P1-09d (the content slot hosts the tab's editor, diff or PR view).
                theme.tokens.chrome.background.swiftUIColor
            }
        }
    }

    private var selectedTab: ResonantCore.Tab? {
        store.state.selectedProject.flatMap { store.state.selectedTab[$0] }.flatMap { store.tab($0) }
    }
}

private extension ResonantCore.Tab {
    var isTerminal: Bool {
        if case .terminal = content { true } else { false }
    }
}

/// VS-01: replaced by P1-09a (the controller's `SessionHost` materializes and swaps terminal trees).
@MainActor
private final class PendingSessionHost: TabContentHost {
    private(set) var materializedTabs: Set<TabID> = []

    func create(_ tab: ResonantCore.Tab) { materializedTabs.insert(tab.id) }
    func show(_ tab: TabID) {}
    func hide(_ tab: TabID) {}
    func discard(_ tab: TabID) { materializedTabs.remove(tab) }
    func surfaces(of tab: TabID) -> [Ghostty.SurfaceView] { [] }
}
