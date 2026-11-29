import AppKit
import GhosttyKit
import os
import AberrantCore
import AberrantUI
import SwiftUI

/// The single owner of the workspace state. Every change runs the reducer through `send`, which hands its
/// effects to the composition.
@MainActor
final class WorkspaceStore: ObservableObject {
    @Published private(set) var state: WorkspaceState
    @Published private(set) var config: AberrantConfig
    var onEffect: (Effect) -> Void = { _ in }

    init(config: AberrantConfig, theme: ThemePair) {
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

    /// Takes a state built outside the reducer, as restore builds one at launch, then runs the effects that bring
    /// the window in line with it.
    func adopt(_ state: WorkspaceState, effects: [Effect]) {
        self.state = state
        for effect in effects { onEffect(effect) }
    }

    func tab(_ id: TabID) -> AberrantCore.Tab? {
        state.tabs.values.lazy.flatMap { $0 }.first { $0.id == id }
    }
}

/// Wires the workspace store to the window, the menu, the theme and the control endpoint. Each later feature adds
/// its wiring in its own `Composition+<Feature>.swift`, called from `init`, so no two tasks edit this file.
@MainActor
final class Composition: ObservableObject {
    private static let logger = Logger(subsystem: "aberrant", category: "composition")

    let store: WorkspaceStore
    let theme: ThemeObserver
    let tokens: TokenStore
    let controller: AberrantWindowController
    let close: CloseController
    @Published private(set) var icons: [ProjectID: Image] = [:]
    /// Pull request states for the tab strip; `wireP5` keeps them current.
    @Published var pullRequestStates: [PullRequestRef: PullRequestState] = [:]
    /// Each project's linked pull requests that have loaded, for the sidebar's chips; `wireP5` keeps them current.
    @Published var projectPullRequests: [ProjectID: [PullRequest]] = [:]
    /// Whether ⌘T's new-tab popover shows over the current tab. View state only: the workspace never sees it.
    @Published var newTabOpen = false

    /// Control handlers the features add before the control host starts; the host serves them all.
    var handlers: [ControlMethod: MethodRegistry.Handler] = [:]
    /// Effects the features act on beyond the tab lifecycle and the theme, such as `notify`.
    var effectObservers: [(Effect) -> Void] = []
    /// The views the features put in the right panel's areas.
    let panelAreas = PanelAreas()
    /// The right panel's content. P3-15p fills it.
    var panel = AnyView(EmptyView())
    /// The pull request block atop a project's Changes list; `wireP5` fills it.
    var changesPullRequests: (ProjectID) -> AnyView = { _ in AnyView(EmptyView()) }
    /// Records notifications instead of posting them while the harness drives the app.
    var notificationRecorder: RecordedNotificationDelivery?
    /// The static files launchers point agents at; nil when they could not be written.
    var launchFiles: AgentLaunchFiles.Paths?
    /// `wireP4` serves it to agents; Settings › Permissions reads and requests through it.
    let computerUse = ComputerUseHelper()

    private let ghostty: Ghostty.App
    let configDirectory: URL
    private let iconStore = ProjectIconStore()
    private let themeSwitcher: ThemeSwitcher
    private let documents: DocumentHost
    private let restore = WorkspaceRestore(paths: AberrantPaths())
    private var passiveSignals: PassiveSignals?
    private var claudeInterrupts: ClaudeInterrupts?

    init(ghostty: Ghostty.App, controller: AberrantWindowController, documents: DocumentHost, theme: ThemeObserver,
         tokens: TokenStore, configDirectory: URL) {
        self.ghostty = ghostty
        self.controller = controller
        self.theme = theme
        self.tokens = tokens
        self.configDirectory = configDirectory
        self.documents = documents
        themeSwitcher = ThemeSwitcher(ghostty: ghostty)
        let config = Self.loadConfig(configDirectory)
        let activeTheme = themeSwitcher.active(among: config.themes) ?? config.themes.first
        let store = WorkspaceStore(config: config, theme: activeTheme ?? ThemePair(ghostty: "", claude: ""))
        self.store = store
        close = CloseController(controller: controller) { [store] in store.state }
        store.onEffect = { [unowned self] in apply($0) }
        controller.closeGate = close
        controller.router.workspace = .init(
            state: { [store] in store.state }, send: { [store] in store.send($0) },
            newTab: { [unowned self] in toggleNewTab() }
        )
        passiveSignals = PassiveSignals(controller: controller) { [store] in store.send($0) }
        claudeInterrupts = ClaudeInterrupts(store: store)
        documents.connect(store: store, theme: theme)
        effectObservers.append { if case .discard(let id) = $0 { documents.close(id) } }
        handlers = coreHandlers()

        wirePanel()
        wireP2()
        wireP3(documents: documents)
        wireP4()
        wireP5(documents: documents)
        wireP6()

        installRootView()
        loadIcons()
        let launch = restore.launch(store.state)
        store.adopt(launch.state, effects: [])
        for effect in launch.effects { apply(effect, restored: true) }
    }

    func saveWorkspace() {
        restore.save(store.state)
    }

    /// Runs a menu, palette, toolbar or shortcut command against the selected project and tab.
    func perform(_ command: AberrantCommand) {
        let state = store.state
        let project = state.selectedProject
        let tabs = project.flatMap { state.tabs[$0] } ?? []
        let selected = project.flatMap { state.selectedTab[$0] }
        let selectedIndex = tabs.firstIndex { $0.id == selected }
        let projectIndex = state.projects.firstIndex { $0.id == project }

        switch command {
        case .newTab:
            toggleNewTab()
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
        case .openInEditor:
            if let file = documents.activeFile {
                EditorLauncher.openInPreferred(file.url, line: file.line)
            } else if let root = project.flatMap({ id in state.projects.first { $0.id == id }?.cwd }) {
                EditorLauncher.openInPreferred(root, line: nil)
            }
        case .openProjectInEditor:
            if let root = project.flatMap({ id in state.projects.first { $0.id == id }?.cwd }) {
                EditorLauncher.openInPreferred(root, line: nil)
            }
        }
    }

    private func send(_ command: WorkspaceCommand) {
        store.send(command)
    }

    private func newTerminal(launcher: LauncherID?) {
        guard let project = store.state.selectedProject else { return }
        send(.newTab(project, .terminal(TerminalSession(launcher: launcher)), id: TabID(rawValue: UUID())))
    }

    /// Shows or hides the new-tab popover. A project with no tabs already lists the options, so it gets none.
    func toggleNewTab() {
        if newTabOpen { return newTabOpen = false }
        guard let project = store.state.selectedProject, store.state.tabs[project]?.isEmpty == false else { return }
        newTabOpen = true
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

    private func apply(_ effect: Effect, restored: Bool = false) {
        switch effect {
        case .materialize(let id):
            if let tab = store.tab(id) {
                controller.host.create(tab, base: surfaceConfiguration(for: tab, runsLauncher: !restored))
            }
            passiveSignals?.sync()
        case .show(let id):
            // Restored tabs other than terminals materialize on first select.
            if let tab = store.tab(id) { controller.host.create(tab) }
            controller.host.show(id)
        case .hide(let id):
            controller.host.hide(id)
        case .discard(let id):
            controller.host.discard(id)
            passiveSignals?.sync()
            Task { [tokens] in await tokens.revoke(id) }
        case .applyTheme(let theme):
            themeSwitcher.apply(theme)
        case .persist:
            restore.save(store.state)
        case .forgetProject(let folder):
            removeProject(at: folder)
        case .confirmDiscardEdits, .notify, .setStaged:
            break
        }
        for observer in effectObservers { observer(effect) }
    }

    // MARK: Debug

    /// The project harness tabs land in when the configuration has none.
    private static let debugProject = Project(
        id: ProjectID(rawValue: "debug"), name: "debug", cwd: URL(fileURLWithPath: "/"), color: .named("blue")
    )

    func debugSnapshot() -> DebugSnapshot {
        DebugSnapshot(workspace: store.state, materializedTabs: controller.host.materializedTabs,
                      palette: theme.tokens.palette, chrome: theme.tokens.chrome)
    }

    /// The harness's `debug.perform`. Creating and showing a tab go through the store, so the snapshot sees what the
    /// host holds; the other actions probe the host or the app.
    func debugPerform(action: String, target: String) throws -> JSONRPC.Value {
        let tab = UUID(uuidString: target).map(TabID.init(rawValue:))
        if let routed = notificationRecorder?.debugPerform(action: action, tab: tab) { return routed }
        switch (action, tab) {
        case ("create-terminal", let tab?):
            createHidden(tab, .terminal(TerminalSession()))
        case ("create-content", let tab?):
            // A pull request tab shows the content placeholder; a file tab would load and close for a missing file.
            createHidden(tab, .pullRequest(PullRequestRef(host: "github.com", repo: "debug/placeholder", number: 1)))
        case ("show", let tab?):
            let start = CACurrentMediaTime()
            // `hide` and `discard` reach the host alone, so the store may already think this tab is shown.
            if !store.send(.selectTab(tab)).contains(.show(tab)) { controller.host.show(tab) }
            return controller.debugState(showMs: (CACurrentMediaTime() - start) * 1000)
        case ("select-project", _):
            // Times the switch through the window's layout and display, which SwiftUI would otherwise defer to the
            // end of the run loop turn, so the number is the main-thread work before the next frame.
            let start = CACurrentMediaTime()
            store.send(.selectProject(ProjectID(rawValue: target)))
            controller.window?.layoutIfNeeded()
            controller.window?.displayIfNeeded()
            return .object(["selectMs": .number((CACurrentMediaTime() - start) * 1000)])
        case ("stock-window", _):
            _ = TerminalController.newWindow(ghostty)
            return .null
        case ("windows", _):
            let workspace = NSApp.windows.filter { $0.windowController is AberrantWindowController && $0.isVisible }
            return .object([
                "workspace": .integer(Int64(workspace.count)),
                "stock": .integer(Int64(TerminalController.all.count)),
                "workspaceRestorable": .bool(workspace.contains { $0.isRestorable }),
            ])
        case ("config", _):
            guard let terminal = ghostty.config.config else { return .null }
            var fontSize: Float = 0
            let key = "font-size"
            _ = ghostty_config_get(terminal, &fontSize, key, UInt(key.utf8.count))
            return .object([
                "fontSize": .number(Double(fontSize)),
                "launchers": .array(store.config.launchers.map { .string($0.name) }),
                "shortcuts": .object(store.config.shortcuts.mapValues { .string($0) }),
                "surface": surfaceFrame(),
            ])
        case ("open-unsaved-document", _):
            let project = ProjectID(rawValue: target)
            store.send(.open(project, .file(RepoPath(rawValue: "notes.md")), pin: true, origin: nil))
            guard let tab = store.state.tabs[project]?.last else { return .null }
            store.send(.setUnsavedEdits(tab.id, true))
            return .string(tab.id.rawValue.uuidString)
        default:
            if let reply = close.debugPerform(action: action, target: target) { return reply }
            return try controller.debugPerform(action: action, target: target)
        }
        return controller.debugState()
    }

    /// Adds the tab without selecting it, as restore and a background tab do, so the host creates it hidden.
    /// The focused terminal's frame in window points from the window's top-left, as `screencapture -l` crops it.
    private func surfaceFrame() -> JSONRPC.Value {
        guard let view = controller.focusedSurface, let window = view.window else { return .null }
        let frame = view.convert(view.bounds, to: nil)
        return .object([
            "x": .number(frame.minX), "y": .number(window.frame.height - frame.maxY),
            "width": .number(frame.width), "height": .number(frame.height),
            "scale": .number(window.backingScaleFactor),
        ])
    }

    private func createHidden(_ id: TabID, _ content: AberrantCore.TabContent) {
        var state = store.state
        if store.tab(id) == nil {
            let project = state.selectedProject ?? state.projects.first?.id ?? Self.debugProject.id
            if !state.projects.contains(where: { $0.id == project }) { state.projects.append(Self.debugProject) }
            state.tabs[project, default: []].append(AberrantCore.Tab(id: id, project: project, content: content))
        }
        store.adopt(state, effects: [.materialize(id)])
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

    private static func loadConfig(_ directory: URL) -> AberrantConfig {
        do {
            return try ConfigLoader.load(from: directory)
        } catch {
            logger.error("Could not load \(directory.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return AberrantConfig()
        }
    }

    func reloadConfig() {
        let config = Self.loadConfig(configDirectory)
        guard config != store.config else { return }
        close.reload(config) { [weak self] config in
            self?.send(.configReloaded(config))
            self?.loadIcons()
        }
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

    private func installRootView() {
        guard let window = controller.window else { return }
        let hosting = NSHostingView(rootView: WorkspaceWindowView(
            controller: controller, store: store, theme: theme, composition: self
        ))
        // The default `.minSize` re-measures the whole root twice per commit; a project switch paid ~60 ms for it.
        hosting.sizingOptions = []
        window.contentMinSize = Self.minimumContentSize
        window.contentView = hosting
    }

    /// The smallest size the expanded sidebar and title row lay out in, as `.minSize` reported it.
    private static let minimumContentSize = NSSize(width: 402, height: 115)
}

private struct WorkspaceWindowView: View {
    let controller: AberrantWindowController
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var theme: ThemeObserver
    @ObservedObject var composition: Composition

    var body: some View {
        WorkspaceRootView(
            state: store.state, config: store.config, pullRequestStates: composition.pullRequestStates,
            projectIcons: composition.icons, projectPullRequests: composition.projectPullRequests,
            dispatch: { store.send($0) }, onCommand: composition.perform,
            projectCandidates: composition.projectCandidates, onAddProject: composition.addProject(at:),
            projectsFile: AberrantPaths().config.appendingPathComponent(ConfigLoader.projectsFileName),
            newTabOpen: $composition.newTabOpen,
            content: { content },
            panel: { composition.panel }
        )
        .environment(\.chromeTheme, theme.tokens.chrome)
        .ignoresSafeArea()
        .task(id: store.state.sidebarCollapsed) {
            (controller.window as? AberrantWindow)?.isSidebarCollapsed = store.state.sidebarCollapsed
        }
    }

    private var content: some View {
        ContentContainer(view: controller.contentContainer)
    }
}

/// The controller's container, where the session host stacks the terminal view and content-tab views.
private struct ContentContainer: NSViewRepresentable {
    let view: NSView

    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

