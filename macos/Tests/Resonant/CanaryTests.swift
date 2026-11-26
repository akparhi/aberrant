import AppKit
import GhosttyKit
import ResonantCore
import XCTest
@testable import Ghostty

/// Sends each terminal menu action while a content tab is active, the way the menu bar would from
/// a key window, and asserts nothing crashes and nothing changes. A missing selector means upstream
/// renamed or dropped a menu item the workspace window relies on.
@MainActor
final class CanaryTests: XCTestCase {
    /// First-responder actions from `MainMenu.xib` that act on the focused terminal. Window, tab and app
    /// actions (new window, close window, full screen, quit, command palette, change tab title) change state
    /// by design and belong to the action matrix.
    private static let terminalActions = [
        "close:", "splitRight:", "splitLeft:", "splitDown:", "splitUp:",
        "copy:", "paste:", "pasteSelection:", "selectAll:",
        "find:", "findNext:", "findPrevious:", "findHide:", "selectionForFind:", "scrollToSelection:",
        "resetFontSize:", "increaseFontSize:", "decreaseFontSize:",
        "changeTitle:", "toggleReadonly:", "toggleTerminalInspector:",
        "splitZoom:", "splitMoveFocusPrevious:", "splitMoveFocusNext:",
        "splitMoveFocusAbove:", "splitMoveFocusBelow:", "splitMoveFocusLeft:", "splitMoveFocusRight:",
        "equalizeSplits:", "moveSplitDividerUp:", "moveSplitDividerDown:", "moveSplitDividerLeft:", "moveSplitDividerRight:",
        "returnToDefaultSize:", "undo:", "redo:",
    ]

    private struct Observed: Equatable {
        var host: [String: JSONRPC.Value]
        var placeholderIsFirstResponder: Bool
        var title: String
        var frame: NSRect
        var hasSheet: Bool
        var visibleWindows: Int
        var pasteboardChanges: Int
        var surfaces: [String]
    }

    private var controller: ResonantWindowController!
    private let terminal = TabID(rawValue: UUID())
    private let content = TabID(rawValue: UUID())

    override func setUp() async throws {
        let ghostty = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.ghostty)
        try XCTSkipIf(ghostty.app == nil, "Ghostty did not start in the test host")
        controller = ResonantWindowController(ghostty)
        controller.window?.orderBack(nil)
        let project = ProjectID(rawValue: "canary")
        controller.host.create(Tab(id: terminal, project: project, content: .terminal(TerminalSession())))
        controller.host.create(Tab(id: content, project: project, content: .file(RepoPath(rawValue: "README.md"))))
        controller.host.show(terminal)
        controller.host.show(content)
        try await settleShell()
    }

    override func tearDown() async throws {
        controller?.host.discard(terminal)
        controller?.host.discard(content)
        controller?.window?.close()
        controller = nil
    }

    func testContentTabShowsPlaceholderWithFocus() throws {
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.firstResponder is ContentPlaceholderView)
        XCTAssertTrue(controller.surfaceTree.isEmpty)
        XCTAssertNil(controller.focusedSurface)
        XCTAssertEqual(controller.host.surfaces(of: terminal).count, 1)

        controller.host.show(terminal)
        XCTAssertFalse(controller.contentContainer.subviews.contains { $0 is ContentPlaceholderView })
        XCTAssertFalse(window.firstResponder is ContentPlaceholderView)
    }

    func testTerminalMenuActionsWithNoSurfaceChangeNothing() throws {
        let window = try XCTUnwrap(controller.window)
        let menuItems = Self.items(in: try XCTUnwrap(NSApp.mainMenu))
        var sent: [String] = []
        var disabled: [String] = []
        var unhandled: [String] = []

        for name in Self.terminalActions {
            let action = NSSelectorFromString(name)
            let item = try XCTUnwrap(menuItems.first { $0.action == action && $0.target == nil }, "No menu item sends \(name)")
            let before = observe(window)
            guard let target = Self.recipient(of: action, in: window) else {
                unhandled.append(name)
                continue
            }
            if let validator = target as? NSMenuItemValidation, !validator.validateMenuItem(item) {
                disabled.append(name)
                continue
            }
            XCTAssertTrue(NSApp.sendAction(action, to: target, from: item), name)
            drainMainQueue()
            XCTAssertEqual(observe(window), before, "\(name) sent to \(type(of: target)) changed state")
            sent.append(name)
        }

        print("CanaryTests: sent \(sent.count), disabled \(disabled), no recipient \(unhandled)")
        XCTAssertFalse(sent.isEmpty)
    }

    private func observe(_ window: NSWindow) -> Observed {
        Observed(
            host: controller.host.debugState(),
            placeholderIsFirstResponder: window.firstResponder is ContentPlaceholderView,
            title: window.title,
            frame: window.frame,
            hasSheet: window.attachedSheet != nil,
            visibleWindows: NSApp.windows.filter(\.isVisible).count,
            pasteboardChanges: NSPasteboard.general.changeCount,
            surfaces: controller.host.surfaces(of: terminal).map { view in
                let size = view.surface.map(ghostty_surface_size)
                return "\(view.id) cell=\(size?.cell_width_px ?? 0)x\(size?.cell_height_px ?? 0) " +
                    "readonly=\(view.readonly) search=\(view.searchState != nil)"
            }
        )
    }

    /// The object AppKit's nil-targeted dispatch would pick if this window were key.
    private static func recipient(of action: Selector, in window: NSWindow) -> AnyObject? {
        var responder: NSResponder? = window.firstResponder
        while let current = responder {
            if current.responds(to: action) { return current }
            responder = current.nextResponder
        }
        let fallbacks: [AnyObject?] = [window.delegate, window.windowController, NSApp, NSApp.delegate]
        return fallbacks.compactMap { $0 }.first { $0.responds(to: action) }
    }

    private static func items(in menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item in [item] + (item.submenu.map(items(in:)) ?? []) }
    }

    /// Waits until the shell stops retitling its surface, so a prompt redraw is not read as a change.
    private func settleShell() async throws {
        let view = try XCTUnwrap(controller.host.surfaces(of: terminal).first)
        var last = view.title
        var stableSince = Date()
        let deadline = Date(timeIntervalSinceNow: 10)
        while Date() < deadline {
            drainMainQueue()
            if view.title != last {
                last = view.title
                stableSince = Date()
            } else if !last.isEmpty, Date().timeIntervalSince(stableSince) > 1 {
                return
            }
        }
    }

    /// Lets core actions posted by a sent action reach the controller before the next observation.
    private func drainMainQueue() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
    }
}
