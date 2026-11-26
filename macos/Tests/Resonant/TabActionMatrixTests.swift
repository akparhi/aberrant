import AppKit
import GhosttyKit
import ResonantCore
import XCTest
@testable import Ghostty

/// The action matrix of the session host: each upstream tab or window action posted for a workspace surface reaches
/// the router once, and one posted for any other surface is left to upstream.
@MainActor
final class TabActionMatrixTests: XCTestCase {
    private final class RecordingCloseGate: WindowCloseGate {
        var asked = 0
        func shouldClose(_ window: NSWindow, stock: () -> Bool) -> Bool {
            asked += 1
            return false
        }
    }

    @MainActor
    private struct Fixture {
        let controller: ResonantWindowController
        let workspace: DebugWorkspace
        let closeGate: RecordingCloseGate

        var router: TabActionRouter { controller.router }
        var tabs: [TabID] { workspace.tabs }
        var selected: TabID? { workspace.state.selectedTab[DebugWorkspace.project] }

        func taken(_ action: TabActionRouter.Action) -> Int64 { router.taken[action, default: 0] }

        @discardableResult
        func openTerminal() -> TabID {
            let tab = TabID(rawValue: UUID())
            workspace.send(.newTab(DebugWorkspace.project, .terminal(TerminalSession()), id: tab))
            return tab
        }

        func surface(of tab: TabID) throws -> Ghostty.SurfaceView {
            try XCTUnwrap(controller.host.surfaces(of: tab).first)
        }

        func post(_ action: TabActionRouter.Action, from surface: Ghostty.SurfaceView, _ userInfo: [AnyHashable: Any] = [:]) {
            NotificationCenter.default.post(name: action.notification, object: surface, userInfo: userInfo)
        }
    }

    private func makeFixture() throws -> Fixture {
        let ghostty = try XCTUnwrap((NSApp.delegate as? AppDelegate)?.ghostty)
        let closeGate = RecordingCloseGate()
        let controller = ResonantWindowController(ghostty, closeGate: closeGate)
        let workspace = DebugWorkspace(host: controller.host)
        controller.router.workspace = workspace.routerWorkspace
        addTeardownBlock { @MainActor in
            for tab in workspace.tabs { workspace.send(.closeTab(tab, discardEdits: true)) }
            controller.window?.close()
        }
        return Fixture(controller: controller, workspace: workspace, closeGate: closeGate)
    }

    private func spin(until condition: () -> Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        return true
    }

    private func answerSheet(of fixture: Fixture, _ response: NSApplication.ModalResponse) throws {
        XCTAssertTrue(spin { fixture.controller.window?.attachedSheet != nil }, "a confirmation sheet appears")
        let window = try XCTUnwrap(fixture.controller.window)
        window.endSheet(try XCTUnwrap(window.attachedSheet), returnCode: response)
        XCTAssertTrue(spin { window.attachedSheet == nil })
    }

    func testHiddenChildExitClosesItsTabWithoutAsking() throws {
        let fixture = try makeFixture()
        let hidden = fixture.openTerminal()
        let shown = fixture.openTerminal()

        fixture.post(.closeSurface, from: try fixture.surface(of: hidden), ["process_alive": false])

        XCTAssertEqual(fixture.tabs, [shown])
        XCTAssertEqual(fixture.controller.host.active, shown)
        XCTAssertNil(fixture.controller.window?.attachedSheet)
        XCTAssertEqual(fixture.taken(.closeSurface), 1)
    }

    func testHiddenLiveProcessKeepsUpstreamConfirmation() throws {
        let fixture = try makeFixture()
        let hidden = fixture.openTerminal()
        fixture.openTerminal()
        let surface = try fixture.surface(of: hidden)

        fixture.post(.closeSurface, from: surface, ["process_alive": true])
        try answerSheet(of: fixture, .alertSecondButtonReturn)
        XCTAssertTrue(fixture.tabs.contains(hidden), "cancel keeps the tab")

        fixture.post(.closeSurface, from: surface, ["process_alive": true])
        try answerSheet(of: fixture, .alertFirstButtonReturn)
        XCTAssertTrue(spin { !fixture.tabs.contains(hidden) }, "confirm closes the tab")
    }

    func testClosingTheActiveTreesLastSurfaceStaysWithUpstreamAndClosesTheTab() throws {
        let fixture = try makeFixture()
        let first = fixture.openTerminal()
        let shown = fixture.openTerminal()

        fixture.post(.closeSurface, from: try fixture.surface(of: shown), ["process_alive": false])

        XCTAssertEqual(fixture.tabs, [first])
        XCTAssertEqual(fixture.selected, first)
        XCTAssertEqual(fixture.taken(.closeSurface), 0, "upstream's handler took it")
    }

    func testNewTabOpensATerminalInTheSelectedProjectAndNoStockTab() throws {
        let fixture = try makeFixture()
        let first = fixture.openTerminal()
        let stockWindows = TerminalController.all.count

        fixture.post(.newTab, from: try fixture.surface(of: first))

        XCTAssertEqual(fixture.tabs.count, 2)
        let opened = try XCTUnwrap(fixture.tabs.last)
        XCTAssertEqual(fixture.selected, opened)
        XCTAssertFalse(fixture.controller.host.surfaces(of: opened).isEmpty)
        XCTAssertEqual(TerminalController.all.count, stockWindows)
        XCTAssertEqual(fixture.taken(.newTab), 1)
    }

    func testCloseTabsToTheRightThenOthers() throws {
        let fixture = try makeFixture()
        let tabs = (0..<4).map { _ in fixture.openTerminal() }
        let surface = try fixture.surface(of: tabs[1])

        fixture.post(.closeTabsToRight, from: surface)
        XCTAssertEqual(fixture.tabs, Array(tabs[0...1]))

        fixture.post(.closeOtherTabs, from: surface)
        XCTAssertEqual(fixture.tabs, [tabs[1]])

        fixture.post(.closeTab, from: surface)
        XCTAssertEqual(fixture.tabs, [])
    }

    func testClosingTabsWithUnsavedEditsAsksOnceForAll() throws {
        let fixture = try makeFixture()
        let terminal = fixture.openTerminal()
        let documents = (0..<2).map { _ in TabID(rawValue: UUID()) }
        for document in documents {
            fixture.workspace.send(.newTab(DebugWorkspace.project, .file(RepoPath(rawValue: "README.md")), id: document))
            fixture.workspace.send(.setUnsavedEdits(document, true))
        }
        fixture.workspace.send(.selectTab(terminal))
        let surface = try fixture.surface(of: terminal)

        fixture.post(.closeOtherTabs, from: surface)
        try answerSheet(of: fixture, .alertSecondButtonReturn)
        XCTAssertEqual(fixture.tabs, [terminal] + documents, "cancel keeps every tab")

        fixture.post(.closeOtherTabs, from: surface)
        try answerSheet(of: fixture, .alertFirstButtonReturn)
        XCTAssertTrue(spin { fixture.tabs == [terminal] }, "confirm closes both documents")
    }

    func testGotoTabSelectsWithinTheProject() throws {
        let fixture = try makeFixture()
        let tabs = (0..<3).map { _ in fixture.openTerminal() }
        let surface = try fixture.surface(of: tabs[0])
        let cases: [(ghostty_action_goto_tab_e, TabID)] = [
            (GHOSTTY_GOTO_TAB_NEXT, tabs[1]),
            (GHOSTTY_GOTO_TAB_PREVIOUS, tabs[2]),
            (GHOSTTY_GOTO_TAB_LAST, tabs[2]),
            (ghostty_action_goto_tab_e(rawValue: 2), tabs[1]),
            (ghostty_action_goto_tab_e(rawValue: 9), tabs[2]),
        ]
        for (goto, expected) in cases {
            fixture.workspace.send(.selectTab(tabs[0]))
            fixture.post(.gotoTab, from: surface, [Ghostty.Notification.GotoTabKey: goto])
            XCTAssertEqual(fixture.selected, expected, "goto \(goto.rawValue)")
            XCTAssertEqual(fixture.controller.host.active, expected)
        }
    }

    func testMoveTabReordersWithinTheProject() throws {
        let fixture = try makeFixture()
        let tabs = (0..<3).map { _ in fixture.openTerminal() }
        let surface = try fixture.surface(of: tabs[0])
        func move(_ amount: Int) {
            let move = Ghostty.Action.MoveTab(c: ghostty_action_move_tab_s(amount: amount))
            fixture.post(.moveTab, from: surface, [Notification.Name.GhosttyMoveTabKey: move])
        }

        move(1)
        XCTAssertEqual(fixture.tabs, [tabs[1], tabs[0], tabs[2]])
        move(-5)
        XCTAssertEqual(fixture.tabs, tabs)
    }

    func testPresentingAHiddenTerminalSelectsItsTab() throws {
        let fixture = try makeFixture()
        let hidden = fixture.openTerminal()
        fixture.openTerminal()

        fixture.post(.presentTerminal, from: try fixture.surface(of: hidden))

        XCTAssertTrue(spin { fixture.selected == hidden && fixture.controller.host.active == hidden })
        XCTAssertEqual(fixture.taken(.presentTerminal), 1)
    }

    func testChangeTabTitleRenamesTheSelectedWorkspaceTab() throws {
        let fixture = try makeFixture()
        fixture.openTerminal()
        let document = TabID(rawValue: UUID())
        fixture.workspace.send(.newTab(DebugWorkspace.project, .file(RepoPath(rawValue: "README.md")), id: document))
        func title() -> String? {
            fixture.workspace.state.tabs[DebugWorkspace.project]?.first { $0.id == document }?.titleOverride
        }

        fixture.controller.changeTabTitle(self)
        XCTAssertTrue(spin { fixture.controller.window?.attachedSheet != nil }, "the title sheet appears")
        let window = try XCTUnwrap(fixture.controller.window)
        let sheet = try XCTUnwrap(window.attachedSheet)
        let field = try XCTUnwrap(Self.textField(in: try XCTUnwrap(sheet.contentView)))
        field.stringValue = "Notes"
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)

        XCTAssertTrue(spin { title() == "Notes" })
        XCTAssertNil(fixture.controller.titleOverride, "the window title is untouched")
    }

    private static func textField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { textField(in: $0) }.first
    }

    func testCloseWindowAsksTheWindowsCloseGate() throws {
        let fixture = try makeFixture()
        let tab = fixture.openTerminal()

        fixture.post(.closeWindow, from: try fixture.surface(of: tab))

        XCTAssertEqual(fixture.closeGate.asked, 1)
        XCTAssertEqual(fixture.taken(.closeWindow), 1)
    }

    func testActionsForASurfaceTheHostDoesNotHoldAreLeftToUpstream() throws {
        let fixture = try makeFixture()
        let tab = fixture.openTerminal()
        let app = try XCTUnwrap(fixture.controller.ghostty.app)
        let foreign = Ghostty.SurfaceView(app, baseConfig: nil)
        let infos: [TabActionRouter.Action: [AnyHashable: Any]] = [
            .closeSurface: ["process_alive": false],
            .gotoTab: [Ghostty.Notification.GotoTabKey: GHOSTTY_GOTO_TAB_NEXT],
            .moveTab: [Notification.Name.GhosttyMoveTabKey: Ghostty.Action.MoveTab(c: ghostty_action_move_tab_s(amount: 1))],
            .toggleFullscreen: [Ghostty.Notification.FullscreenModeKey: FullscreenMode.nonNative],
        ]

        for action in TabActionRouter.Action.allCases {
            fixture.post(action, from: foreign, infos[action] ?? [:])
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))

        XCTAssertEqual(fixture.router.taken, [:])
        XCTAssertEqual(fixture.tabs, [tab])
        XCTAssertEqual(fixture.closeGate.asked, 0)
        XCTAssertNil(fixture.controller.window?.attachedSheet)
    }
}
