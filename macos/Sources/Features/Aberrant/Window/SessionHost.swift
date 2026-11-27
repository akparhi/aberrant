import AppKit
import GhosttyKit
import IOSurface
import QuartzCore
import AberrantCore

/// Supplies the configuration for a tab's new surfaces, its first one and every split.
protocol SplitEnvironment {
    @MainActor func configuration(for tab: TabID, base: Ghostty.SurfaceConfiguration?) -> Ghostty.SurfaceConfiguration?
}

struct InheritedSplitEnvironment: SplitEnvironment {
    func configuration(for tab: TabID, base: Ghostty.SurfaceConfiguration?) -> Ghostty.SurfaceConfiguration? {
        base
    }
}

/// Variant A of the session host: every tab keeps its own split tree, and the active
/// terminal tab's tree is swapped into the window controller's `surfaceTree`.
@MainActor
final class SessionHost: TabContentHost {
    typealias Tree = SplitTree<Ghostty.SurfaceView>

    private final class HostedTerminal {
        /// Empty while the tab is active; its tree then lives in the controller's `surfaceTree`.
        var parked: Tree
        weak var focus: Ghostty.SurfaceView?
        let undo = ExpiringUndoManager()

        init(_ surface: Ghostty.SurfaceView) {
            parked = Tree(view: surface)
            focus = surface
        }
    }

    private enum Body {
        case terminal(HostedTerminal)
        case content
    }

    struct FocusCounters {
        var immediate: Int64 = 0
        var deferred: Int64 = 0
        var dropped: Int64 = 0
    }

    private static let focusRetryLimit = 50

    private unowned let controller: AberrantWindowController
    private let environment: any SplitEnvironment
    private let contentSlot: any ContentSlot
    private var bodies: [TabID: Body] = [:]
    private(set) var active: TabID?
    private var focusGeneration = 0
    private(set) var focusCounters = FocusCounters()

    init(controller: AberrantWindowController, environment: any SplitEnvironment, contentSlot: any ContentSlot) {
        self.controller = controller
        self.environment = environment
        self.contentSlot = contentSlot
    }

    var materializedTabs: Set<TabID> { Set(bodies.keys) }

    var undoManager: ExpiringUndoManager? {
        guard let active, case .terminal(let terminal)? = bodies[active] else { return nil }
        return terminal.undo
    }

    func create(_ tab: Tab) {
        create(tab, base: nil)
    }

    /// `base` carries the tab's first surface's directory and launcher command; splits start from their parent.
    func create(_ tab: Tab, base: Ghostty.SurfaceConfiguration?) {
        guard bodies[tab.id] == nil else { return }
        switch tab.content {
        case .terminal:
            guard let app = controller.ghostty.app else { return }
            let surface = Ghostty.SurfaceView(app, baseConfig: environment.configuration(for: tab.id, base: base))
            setVisible(false, surface)
            bodies[tab.id] = .terminal(HostedTerminal(surface))
        case .file, .diff, .pullRequest, .chooser:
            bodies[tab.id] = .content
        }
    }

    func show(_ tab: TabID) {
        guard let body = bodies[tab], active != tab else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let active { hide(active) }
        focusGeneration += 1
        active = tab
        switch body {
        case .terminal(let terminal):
            controller.surfaceTree = terminal.parked
            terminal.parked = Tree()
            let visible = isWindowVisible
            for view in controller.surfaceTree { setVisible(visible, view) }
            focus(terminal.focus ?? controller.surfaceTree.first { _ in true }, generation: focusGeneration)
        case .content:
            contentSlot.show(tab, in: controller.contentContainer)
        }
    }

    func hide(_ tab: TabID) {
        guard active == tab, let body = bodies[tab] else { return }
        focusGeneration += 1
        active = nil
        let window = controller.window
        switch body {
        case .terminal(let terminal):
            let tree = controller.surfaceTree
            if let responder = window?.firstResponder as? Ghostty.SurfaceView, tree.contains(responder) {
                terminal.focus = responder
            }
            window?.makeFirstResponder(nil)
            terminal.parked = tree
            controller.surfaceTree = Tree()
            for view in tree {
                view.focusDidChange(false)
                setVisible(false, view)
            }
        case .content:
            contentSlot.hide(tab)
        }
    }

    func discard(_ tab: TabID) {
        let wasShowingTerminal = active == tab && surfaces(of: tab).isEmpty == false
        hide(tab)
        // Dropping the manager releases its undo closures; `removeAllActions()` hit a Swift exclusivity trap in P0-09a.
        bodies.removeValue(forKey: tab)
        if wasShowingTerminal { controller.remountTerminalView() }
    }

    func surfaces(of tab: TabID) -> [Ghostty.SurfaceView] {
        guard case .terminal(let terminal)? = bodies[tab] else { return [] }
        return Array(tree(of: tab, terminal))
    }

    /// The tab whose tree holds the surface, hidden tabs included.
    func tab(containing surface: Ghostty.SurfaceView) -> TabID? {
        bodies.keys.first { surfaces(of: $0).contains(surface) }
    }

    /// Removes the surface's node from whichever tab holds it, with undo on that tab's manager.
    func remove(_ surface: Ghostty.SurfaceView) {
        guard let tab = tab(containing: surface), case .terminal(let terminal)? = bodies[tab],
              let node = tree(of: tab, terminal).root?.node(view: surface) else { return }
        replace(tab, terminal, with: tree(of: tab, terminal).removing(node), focus: nil, undoAction: "Close Terminal")
    }

    func replaceActiveTree(_ tree: Tree, focus: Ghostty.SurfaceView?, undoAction: String?) {
        guard let active, case .terminal(let terminal)? = bodies[active] else { return }
        replace(active, terminal, with: tree, focus: focus, undoAction: undoAction)
    }

    func recordFocus(_ view: Ghostty.SurfaceView) {
        guard let active, case .terminal(let terminal)? = bodies[active], controller.surfaceTree.contains(view) else { return }
        terminal.focus = view
    }

    private func tree(of tab: TabID, _ terminal: HostedTerminal) -> Tree {
        active == tab ? controller.surfaceTree : terminal.parked
    }

    private func replace(
        _ tab: TabID, _ terminal: HostedTerminal, with tree: Tree, focus target: Ghostty.SurfaceView?, undoAction: String?
    ) {
        let oldTree = self.tree(of: tab, terminal)
        let oldFocus = terminal.focus
        if let target { terminal.focus = target }
        if active == tab {
            controller.surfaceTree = tree
            let visible = isWindowVisible
            for view in tree where !oldTree.contains(view) { setVisible(visible, view) }
            if let target {
                focusGeneration += 1
                focus(target, generation: focusGeneration)
            }
        } else {
            terminal.parked = tree
        }
        for view in oldTree where !tree.contains(view) {
            view.focusDidChange(false)
            setVisible(false, view)
        }

        terminal.undo.inOwnGroup {
            if let undoAction { terminal.undo.setActionName(undoAction) }
            // Registering the inverse from inside an undo lands it on the redo stack, so redo needs no second closure.
            terminal.undo.registerUndo(withTarget: terminal, expiresAfter: controller.undoExpiration) { [weak self, weak oldFocus] terminal in
                guard let self, case .terminal(let current)? = self.bodies[tab], current === terminal else { return }
                self.replace(tab, terminal, with: oldTree, focus: oldFocus, undoAction: undoAction)
            }
        }
    }

    /// Focuses at once when the view is mounted, then checks again after SwiftUI's next update,
    /// because a remount resigns the first responder.
    private func focus(_ view: Ghostty.SurfaceView?, generation: Int, attempt: Int = 0, landed: Bool = false) {
        guard let view, generation == focusGeneration, controller.surfaceTree.contains(view) else {
            if !landed { focusCounters.dropped += 1 }
            return
        }
        var landed = landed
        if let window = controller.window, view.window === window {
            if landed, window.firstResponder is Ghostty.SurfaceView { return }
            window.makeFirstResponder(view)
            controller.focusedSurfaceDidChange(to: view)
            if attempt == 0 { focusCounters.immediate += 1 } else { focusCounters.deferred += 1 }
            landed = true
        }
        guard attempt < Self.focusRetryLimit else {
            if !landed { focusCounters.dropped += 1 }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { [weak self, weak view] in
            self?.focus(view, generation: generation, attempt: attempt + 1, landed: landed)
        }
    }

    private var isWindowVisible: Bool {
        controller.window?.occlusionState.contains(.visible) ?? false
    }

    private func setVisible(_ visible: Bool, _ view: Ghostty.SurfaceView) {
        guard let surface = view.surface else { return }
        ghostty_surface_set_occlusion(surface, visible)
        view.isWindowVisible = visible
        // Occlusion frees the swap chain but the layer keeps showing its last frame. Stock's hidden tabs sit in
        // ordered-out windows, where that frame is reclaimable; a parked view's would stay dirty, one frame per tab.
        if let frame = view.layer?.contents as? IOSurface {
            let nonVolatile: IOSurfacePurgeabilityState = []
            frame.setPurgeable(visible ? nonVolatile : .purgeableVolatile, oldState: nil)
        }
    }
}

private extension UndoManager {
    /// Runs `register` in an undo group of its own when no group is open. AppKit closes an event-driven
    /// group only when the next event arrives, so a change made without one, such as from the control
    /// socket, would sit in an open group that expiry cannot clear.
    func inOwnGroup(_ register: () -> Void) {
        guard groupingLevel == 0 else { return register() }
        groupsByEvent = false
        beginUndoGrouping()
        register()
        endUndoGrouping()
        groupsByEvent = true
    }
}

extension SessionHost {
    func debugState() -> [String: JSONRPC.Value] {
        let window = controller.window
        func id(_ view: Ghostty.SurfaceView?) -> JSONRPC.Value {
            view.map { .string($0.id.uuidString) } ?? .null
        }
        var tabs: [String: JSONRPC.Value] = [:]
        for (tab, body) in bodies {
            switch body {
            case .terminal(let terminal):
                tabs[tab.rawValue.uuidString] = .object([
                    "kind": .string("terminal"),
                    "focus": id(terminal.focus),
                    "surfaces": .array(tree(of: tab, terminal).map { view in
                        .object([
                            "id": id(view),
                            "visible": .bool(view.isWindowVisible),
                            "pid": .integer(Int64(view.surface.map(ghostty_surface_foreground_pid) ?? 0)),
                        ])
                    }),
                ])
            case .content:
                tabs[tab.rawValue.uuidString] = .object(["kind": .string("content"), "focus": .null, "surfaces": .array([])])
            }
        }
        return [
            "active": active.map { .string($0.rawValue.uuidString) } ?? .null,
            "tabs": .object(tabs),
            "tree": .array(controller.surfaceTree.map { id($0) }),
            "firstResponder": id(window?.firstResponder as? Ghostty.SurfaceView),
            "focusedSurface": id(controller.focusedSurface),
            "windowVisible": .bool(isWindowVisible),
            "windowNumber": .integer(Int64(window?.windowNumber ?? 0)),
            "canUndo": .bool(window?.undoManager?.canUndo ?? false),
            "canRedo": .bool(window?.undoManager?.canRedo ?? false),
            "undoTimeoutMs": .integer(Int64(controller.undoExpiration.timeInterval * 1000)),
        ]
    }
}
