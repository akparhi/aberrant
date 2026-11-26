import AppKit
import ResonantCore

@MainActor
final class ResonantWindowController: BaseTerminalController {
    private let workspace = WorkspaceState(theme: ThemePair(ghostty: "", claude: ""))

    init(_ ghostty: Ghostty.App) {
        super.init(ghostty, surfaceTree: .init())
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Resonant"
        window.tabbingMode = .disallowed
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func debugSnapshot() -> DebugSnapshot {
        DebugSnapshot(workspace: workspace, materializedTabs: [])
    }
}
