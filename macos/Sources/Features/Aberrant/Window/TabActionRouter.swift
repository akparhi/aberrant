import AppKit
import GhosttyKit
import AberrantCore

/// Takes upstream's tab and window actions for the surfaces the session host holds, hidden tabs included, and turns
/// each into a workspace command. A surface the host does not hold is left to upstream's handlers, so every action has
/// exactly one recipient. Splits, the palette and closing a surface in the active tree stay with the inherited handlers.
@MainActor
final class TabActionRouter: NSObject {
    /// Reads and changes the workspace. The composition points it at its store.
    struct Workspace {
        var state: () -> WorkspaceState
        var send: (WorkspaceCommand) -> Void
        /// Ghostty's `new_tab`, which ⌘T reaches when the menu does not take it first.
        var newTab: () -> Void

        static let detached = Workspace(
            state: { WorkspaceState(theme: ThemePair(ghostty: "", claude: "")) }, send: { _ in }, newTab: {}
        )
    }

    enum Action: String, CaseIterable {
        case newTab, closeSurface, closeTab, closeOtherTabs, closeTabsToRight, closeWindow
        case gotoTab, moveTab, toggleFullscreen, presentTerminal

        var notification: Notification.Name {
            switch self {
            case .newTab: Ghostty.Notification.ghosttyNewTab
            case .closeSurface: Ghostty.Notification.ghosttyCloseSurface
            case .closeTab: .ghosttyCloseTab
            case .closeOtherTabs: .ghosttyCloseOtherTabs
            case .closeTabsToRight: .ghosttyCloseTabsOnTheRight
            case .closeWindow: .ghosttyCloseWindow
            case .gotoTab: Ghostty.Notification.ghosttyGotoTab
            case .moveTab: .ghosttyMoveTab
            case .toggleFullscreen: Ghostty.Notification.ghosttyToggleFullscreen
            case .presentTerminal: Ghostty.Notification.ghosttyPresentTerminal
            }
        }
    }

    private static let actions = Dictionary(uniqueKeysWithValues: Action.allCases.map { ($0.notification, $0) })
    private static let liveProcessWarning =
        "The terminal still has a running process. If you close the terminal the process will be killed."

    var workspace = Workspace.detached
    /// How many notifications of each action this router took.
    private(set) var taken: [Action: Int64] = [:]
    private unowned let controller: AberrantWindowController
    private var debugWorkspace: DebugWorkspace?

    init(controller: AberrantWindowController) {
        self.controller = controller
    }

    func observe() {
        for name in Self.actions.keys {
            NotificationCenter.default.addObserver(self, selector: #selector(route(_:)), name: name, object: nil)
        }
    }

    /// Closes a terminal tab whose last surface closed.
    func treeEmptied(_ tab: TabID) {
        workspace.send(.closeTab(tab, discardEdits: false))
    }

    /// Renames the selected workspace tab. Upstream's Change Tab Title, from the menu or either keybind target, ends
    /// here instead of in the window's title override.
    func promptTabTitle() {
        let state = workspace.state()
        guard let window = controller.window, let project = state.selectedProject, let id = state.selectedTab[project],
              let tab = state.tabs[project]?.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Change Tab Title"
        alert.informativeText = "Leave blank to restore the default."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
        field.stringValue = tab.titleOverride ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            self?.workspace.send(.renameTab(id, field.stringValue.isEmpty ? nil : field.stringValue))
        }
    }

    private var host: SessionHost { controller.host }

    @objc private func route(_ notification: Notification) {
        guard let action = Self.actions[notification.name],
              let surface = notification.object as? Ghostty.SurfaceView,
              let tab = host.tab(containing: surface),
              take(action, from: surface, in: tab, notification.userInfo) else { return }
        taken[action, default: 0] += 1
    }

    private func take(_ action: Action, from surface: Ghostty.SurfaceView, in tab: TabID, _ info: [AnyHashable: Any]?) -> Bool {
        let inActiveTree = controller.surfaceTree.contains(surface)
        switch action {
        case .newTab:
            workspace.newTab()
        case .closeSurface:
            guard !inActiveTree else { return false }
            closeHidden(surface, processAlive: info?["process_alive"] as? Bool ?? false)
        case .closeTab:
            close([tab])
        case .closeOtherTabs:
            close(siblings(of: tab).filter { $0 != tab })
        case .closeTabsToRight:
            close(Array(siblings(of: tab).drop { $0 != tab }.dropFirst()))
        case .closeWindow:
            controller.window?.performClose(nil)
        case .gotoTab:
            guard let raw = info?[Ghostty.Notification.GotoTabKey] as? ghostty_action_goto_tab_e,
                  let target = gotoTarget(raw, from: tab) else { return false }
            workspace.send(.selectTab(target))
        case .moveTab:
            guard let move = info?[Notification.Name.GhosttyMoveTabKey] as? Ghostty.Action.MoveTab, move.amount != 0,
                  let index = siblings(of: tab).firstIndex(of: tab) else { return false }
            workspace.send(.moveTab(tab, toIndex: index + move.amount))
        case .toggleFullscreen:
            guard let mode = info?[Ghostty.Notification.FullscreenModeKey] as? FullscreenMode else { return false }
            controller.toggleFullscreen(mode: mode)
        case .presentTerminal:
            guard !inActiveTree else { return false }
            // The next turn, so upstream's handler for this same post sees the tab still hidden, in whatever order
            // the notification center calls the two.
            DispatchQueue.main.async { [weak self, weak surface] in
                if let self, let surface { self.present(surface, in: tab) }
            }
        }
        return true
    }

    private func project(of tab: TabID) -> ProjectID? {
        workspace.state().tabs.first { $0.value.contains { $0.id == tab } }?.key
    }

    /// The tabs of the tab's project, in order.
    private func siblings(of tab: TabID) -> [TabID] {
        guard let project = project(of: tab) else { return [] }
        return workspace.state().tabs[project, default: []].map(\.id)
    }

    /// Mirrors upstream's `onGotoTab`: previous and next wrap, a position past the end means the last tab.
    private func gotoTarget(_ raw: ghostty_action_goto_tab_e, from tab: TabID) -> TabID? {
        let tabs = siblings(of: tab)
        guard let current = tabs.firstIndex(of: tab) else { return nil }
        switch raw {
        case GHOSTTY_GOTO_TAB_PREVIOUS: return tabs[(current + tabs.count - 1) % tabs.count]
        case GHOSTTY_GOTO_TAB_NEXT: return tabs[(current + 1) % tabs.count]
        case GHOSTTY_GOTO_TAB_LAST: return tabs.last
        default: return raw.rawValue >= 1 ? tabs[min(Int(raw.rawValue), tabs.count) - 1] : nil
        }
    }

    private func close(_ tabs: [TabID]) {
        guard !tabs.isEmpty else { return }
        let live = Set(tabs.filter { host.surfaces(of: $0).contains(where: \.needsConfirmQuit) })
        let plan = closePlan(workspace.state(), closing: .tabs(Set(tabs)), facts: LiveFacts(liveProcessTabs: live))
        guard plan.decision != .close else {
            for tab in tabs { workspace.send(.closeTab(tab, discardEdits: false)) }
            return
        }
        controller.confirmClose(
            messageText: tabs.count == 1 ? "Close Tab?" : "Close \(tabs.count) Tabs?",
            informativeText: Self.warning(for: plan)
        ) { [weak self] in
            for tab in tabs { self?.workspace.send(.closeTab(tab, discardEdits: true)) }
        }
    }

    private static func warning(for plan: ClosePlan) -> String {
        let affected = plan.groups.flatMap(\.tabs)
        let running = affected.filter { $0.reasons.contains(.liveProcess) }.count
        let unsaved = affected.filter { !$0.reasons.isDisjoint(with: [.unsavedEdits, .pendingSave]) }.count
        var lines: [String] = []
        if running > 0 { lines.append("\(tabs(running)) a running process, which closing kills.") }
        if unsaved > 0 { lines.append("\(tabs(unsaved)) unsaved edits, which closing discards.") }
        return lines.joined(separator: "\n")
    }

    private static func tabs(_ count: Int) -> String {
        count == 1 ? "1 tab has" : "\(count) tabs have"
    }

    /// A hidden tab's surface, usually because its child exited. Upstream asks first when the process is alive.
    private func closeHidden(_ surface: Ghostty.SurfaceView, processAlive: Bool) {
        guard processAlive else { return remove(surface) }
        controller.confirmClose(messageText: "Close Terminal?", informativeText: Self.liveProcessWarning) { [weak self, weak surface] in
            if let self, let surface { self.remove(surface) }
        }
    }

    private func remove(_ surface: Ghostty.SurfaceView) {
        guard let tab = host.tab(containing: surface) else { return }
        host.remove(surface)
        if host.surfaces(of: tab).isEmpty { treeEmptied(tab) }
    }

    private func present(_ surface: Ghostty.SurfaceView, in tab: TabID) {
        workspace.send(.selectTab(tab))
        guard controller.surfaceTree.contains(surface) else { return }
        controller.window?.makeKeyAndOrderFront(nil)
        Ghostty.moveFocus(to: surface)
        Ghostty.moveFocus(to: surface, delay: 0.1)
        surface.highlight()
    }
}

/// Runs the reducer and applies the tab lifecycle effects to the host, so the harness and the app tests can drive the
/// router without the composition's store.
@MainActor
final class DebugWorkspace {
    static let project = ProjectID(rawValue: "route")

    private(set) var state = WorkspaceState(theme: ThemePair(ghostty: "", claude: ""))
    /// How many times the router asked for the new-tab popover, which only the composition draws.
    private(set) var newTabRequests = 0
    private unowned let host: SessionHost

    init(host: SessionHost) {
        self.host = host
        let home = FileManager.default.homeDirectoryForCurrentUser
        send(.configReloaded(AberrantConfig(projects: [Project(id: Self.project, name: "route", cwd: home, color: .named("blue"))])))
    }

    var routerWorkspace: TabActionRouter.Workspace {
        .init(state: { [unowned self] in state }, send: { [unowned self] in send($0) },
              newTab: { [unowned self] in newTabRequests += 1 })
    }

    var tabs: [TabID] { state.tabs[Self.project, default: []].map(\.id) }

    func send(_ command: WorkspaceCommand) {
        for effect in reduce(&state, command) {
            switch effect {
            case .materialize(let id):
                if let tab = state.tabs.values.joined().first(where: { $0.id == id }) { host.create(tab) }
            case .show(let id):
                host.show(id)
            case .hide(let id):
                host.hide(id)
            case .discard(let id):
                host.discard(id)
            case .confirmDiscardEdits, .applyTheme, .notify, .persist, .setStaged, .forgetProject:
                break
            }
        }
    }
}

extension TabActionRouter {
    /// Harness actions for `p1-tab-actions`, or nil for an action this router does not know.
    func debugPerform(action: String, target: String) throws -> JSONRPC.Value? {
        let args = target.split(separator: ":").map(String.init)
        switch action {
        case "route-attach":
            let debug = DebugWorkspace(host: host)
            debugWorkspace = debug
            workspace = debug.routerWorkspace
        case "route-new-terminal":
            debugWorkspace?.send(.newTab(DebugWorkspace.project, .terminal(TerminalSession()), id: try tabID(target)))
        case "route-new-file":
            let tab = try tabID(target)
            debugWorkspace?.send(.newTab(DebugWorkspace.project, .file(RepoPath(rawValue: "README.md")), id: tab))
            debugWorkspace?.send(.setUnsavedEdits(tab, true))
        case "route-select":
            debugWorkspace?.send(.selectTab(try tabID(target)))
        case "route-post":
            guard let name = args.first, let action = Action(rawValue: name), args.count >= 2 else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            NotificationCenter.default.post(
                name: action.notification, object: try surface(args[1]), userInfo: try Self.userInfo(action, args.dropFirst(2).first)
            )
        case "route-type":
            guard args.count == 2, let surface = try surface(args[0]).surface else { throw JSONRPC.RPCError(code: .invalidParams) }
            // The `text:` binding writes to the pty as typed; `ghostty_surface_text` pastes, and a bracketed paste never runs.
            let action = "text:\(args[1])\\r"
            _ = ghostty_surface_binding_action(surface, action, UInt(action.utf8.count))
        case "route-open-stock":
            _ = TerminalController.newWindow(controller.ghostty)
        case "route-open-quick":
            (NSApp.delegate as? AppDelegate)?.quickController.animateIn()
        case "route-answer-sheets":
            let response: NSApplication.ModalResponse = target == "confirm" ? .alertFirstButtonReturn : .alertSecondButtonReturn
            for window in NSApp.windows {
                if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: response) }
            }
        case "route-state":
            break
        default:
            return nil
        }
        return debugState()
    }

    private static func userInfo(_ action: Action, _ argument: String?) throws -> [AnyHashable: Any] {
        switch action {
        case .closeSurface:
            return ["process_alive": argument == "alive"]
        case .gotoTab:
            guard let argument, let raw = Int32(argument) else { throw JSONRPC.RPCError(code: .invalidParams) }
            return [Ghostty.Notification.GotoTabKey: ghostty_action_goto_tab_e(rawValue: raw)]
        case .moveTab:
            guard let argument, let amount = Int(argument) else { throw JSONRPC.RPCError(code: .invalidParams) }
            return [Notification.Name.GhosttyMoveTabKey: Ghostty.Action.MoveTab(c: ghostty_action_move_tab_s(amount: amount))]
        case .toggleFullscreen:
            return [Ghostty.Notification.FullscreenModeKey: FullscreenMode.nonNative]
        case .newTab, .closeTab, .closeOtherTabs, .closeTabsToRight, .closeWindow, .presentTerminal:
            return [:]
        }
    }

    private func tabID(_ target: String) throws -> TabID {
        guard let uuid = UUID(uuidString: target) else { throw JSONRPC.RPCError(code: .invalidParams) }
        return TabID(rawValue: uuid)
    }

    private func surface(_ id: String) throws -> Ghostty.SurfaceView {
        let hosted = host.materializedTabs.flatMap { host.surfaces(of: $0) }
        let stock = NSApp.windows.compactMap { $0.windowController as? BaseTerminalController }.flatMap { Array($0.surfaceTree) }
        guard let surface = (hosted + stock).first(where: { $0.id.uuidString == id }) else {
            throw JSONRPC.RPCError(code: .notFound)
        }
        return surface
    }

    private func debugState() -> JSONRPC.Value {
        func ids(_ surfaces: some Sequence<Ghostty.SurfaceView>) -> JSONRPC.Value {
            .array(surfaces.map { .string($0.id.uuidString) })
        }
        let others = NSApp.windows.compactMap { window -> JSONRPC.Value? in
            guard let other = window.windowController as? BaseTerminalController, other !== controller else { return nil }
            return .object([
                "kind": .string(other is QuickTerminalController ? "quick" : "stock"),
                "visible": .bool(window.isVisible),
                "tabs": .integer(Int64(window.tabbedWindows?.count ?? 1)),
                "sheet": .bool(window.attachedSheet != nil),
                "surfaces": ids(other.surfaceTree),
            ])
        }
        let state = workspace.state()
        let window = controller.window
        return .object([
            "taken": .object(Dictionary(uniqueKeysWithValues: Action.allCases.map { ($0.rawValue, .integer(taken[$0] ?? 0)) })),
            "tabs": .array((debugWorkspace?.tabs ?? []).map { tab in
                .object(["id": .string(tab.rawValue.uuidString), "surfaces": ids(host.surfaces(of: tab))])
            }),
            "selected": state.selectedProject.flatMap { state.selectedTab[$0] }.map { .string($0.rawValue.uuidString) } ?? .null,
            "active": host.active.map { .string($0.rawValue.uuidString) } ?? .null,
            "sheet": .bool(window?.attachedSheet != nil),
            "fullscreen": .bool(controller.fullscreenStyle?.isFullscreen ?? false),
            "windowVisible": .bool(window?.isVisible ?? false),
            "others": .array(others),
        ])
    }
}
