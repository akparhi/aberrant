import AppKit
import QuartzCore
import ResonantCore
import SwiftUI

/// Opens the command palette for the workspace window.
protocol CommandPalette {
    @MainActor func toggle(stock: () -> Void)
}

/// Decides whether the workspace window may close.
protocol WindowCloseGate {
    @MainActor func shouldClose(_ window: NSWindow, stock: () -> Bool) -> Bool
}

struct StockCommandPalette: CommandPalette {
    func toggle(stock: () -> Void) { stock() }
}

struct StockWindowCloseGate: WindowCloseGate {
    func shouldClose(_ window: NSWindow, stock: () -> Bool) -> Bool { stock() }
}

@MainActor
final class ResonantWindowController: BaseTerminalController {
    private static let debugProject = ProjectID(rawValue: "debug")

    private let workspace = WorkspaceState(theme: ThemePair(ghostty: "", claude: ""))
    private let environment: any SplitEnvironment
    private let contentSlot: any ContentSlot
    private let palette: any CommandPalette
    private let closeGate: any WindowCloseGate
    // yagni: one manager shared by all content tabs, per-tab once P1-09d hosts editable content.
    private let contentUndo = UndoManager()
    /// Holds the terminal view, with content-tab views stacked above it by the content slot.
    let contentContainer = NSView()
    private var terminalView: NSView?
    private(set) lazy var host = SessionHost(controller: self, environment: environment, contentSlot: contentSlot)
    private(set) lazy var router = TabActionRouter(controller: self)

    init(
        _ ghostty: Ghostty.App,
        environment: any SplitEnvironment = InheritedSplitEnvironment(),
        contentSlot: any ContentSlot = EmptyContentSlot(),
        palette: any CommandPalette = StockCommandPalette(),
        closeGate: any WindowCloseGate = StockWindowCloseGate()
    ) {
        self.environment = environment
        self.contentSlot = contentSlot
        self.palette = palette
        self.closeGate = closeGate
        super.init(ghostty, surfaceTree: .init())
        let window = ResonantWindow()
        window.delegate = self
        window.contentView = contentContainer
        remountTerminalView()
        self.window = window
        router.observe()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Rebuilds the SwiftUI terminal view. Its focus state keeps the last focused surface, and with it
    /// that surface's PTY, alive until another surface takes focus.
    func remountTerminalView() {
        terminalView?.removeFromSuperview()
        let view = NSHostingView(rootView: TerminalView(ghostty: ghostty, viewModel: self, delegate: self))
        view.frame = contentContainer.bounds
        view.autoresizingMask = [.width, .height]
        contentContainer.addSubview(view, positioned: .below, relativeTo: nil)
        terminalView = view
    }

    override var undoManager: ExpiringUndoManager? {
        host.undoManager
    }

    override func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        // A nil answer makes AppKit create and keep its own manager, which then hides every tab's.
        host.undoManager ?? contentUndo
    }

    override func replaceSurfaceTree(
        _ newTree: SplitTree<Ghostty.SurfaceView>,
        moveFocusTo newView: Ghostty.SurfaceView? = nil,
        moveFocusFrom oldView: Ghostty.SurfaceView? = nil,
        undoAction: String? = nil
    ) {
        let tab = host.active
        host.replaceActiveTree(newTree, focus: newView, undoAction: undoAction)
        if let tab, newTree.isEmpty { router.treeEmptied(tab) }
    }

    override func promptTabTitle() {
        router.promptTabTitle()
    }

    @discardableResult
    override func newSplit(
        at oldView: Ghostty.SurfaceView,
        direction: SplitTree<Ghostty.SurfaceView>.NewDirection,
        baseConfig config: Ghostty.SurfaceConfiguration? = nil
    ) -> Ghostty.SurfaceView? {
        guard let tab = host.active else { return nil }
        return super.newSplit(at: oldView, direction: direction, baseConfig: environment.configuration(for: tab, base: config))
    }

    override func focusedSurfaceDidChange(to view: Ghostty.SurfaceView?) {
        if let view {
            guard surfaceTree.contains(view) else { return }
            host.recordFocus(view)
        }
        super.focusedSurfaceDidChange(to: view)
    }

    override func toggleCommandPalette(_ sender: Any?) {
        palette.toggle { super.toggleCommandPalette(sender) }
    }

    override func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeGate.shouldClose(sender) { super.windowShouldClose(sender) }
    }

    func debugSnapshot() -> DebugSnapshot {
        DebugSnapshot(workspace: workspace, materializedTabs: host.materializedTabs)
    }

    func debugPerform(action: String, target: String) throws -> JSONRPC.Value {
        let tab = UUID(uuidString: target).map(TabID.init(rawValue:))
        var showMs: Double?
        switch (action, tab) {
        case ("create-terminal", let tab?):
            host.create(Tab(id: tab, project: Self.debugProject, content: .terminal(TerminalSession())))
        case ("create-content", let tab?):
            host.create(Tab(id: tab, project: Self.debugProject, content: .file(RepoPath(rawValue: "README.md"))))
        case ("show", let tab?):
            let start = CACurrentMediaTime()
            host.show(tab)
            showMs = (CACurrentMediaTime() - start) * 1000
        case ("hide", let tab?):
            host.hide(tab)
        case ("discard", let tab?):
            host.discard(tab)
        case ("split-right", _):
            guard let focusedSurface else { throw JSONRPC.RPCError(code: .unavailable) }
            newSplit(at: focusedSurface, direction: .right)
        case ("close-focused-split", _):
            guard let focusedSurface else { throw JSONRPC.RPCError(code: .unavailable) }
            closeSurface(focusedSurface, withConfirmation: false)
        case ("undo", _):
            window?.undoManager?.undo()
        case ("redo", _):
            window?.undoManager?.redo()
        case ("order-front", _):
            window?.orderFrontRegardless()
        case ("order-back", _):
            window?.orderBack(nil)
        case ("state", _):
            break
        default:
            guard let routed = try router.debugPerform(action: action, target: target) else {
                throw JSONRPC.RPCError(code: .invalidParams)
            }
            return routed
        }
        var state = host.debugState()
        state["showMs"] = showMs.map(JSONRPC.Value.number) ?? .null
        return .object(state)
    }

    func debugCounters() -> [String: Int64] {
        let focus = host.focusCounters
        let routed = router.taken.map { ("route.\($0.key.rawValue)", $0.value) }
        return ["focusImmediate": focus.immediate, "focusDeferred": focus.deferred, "focusDropped": focus.dropped]
            .merging(routed) { $1 }
    }
}
