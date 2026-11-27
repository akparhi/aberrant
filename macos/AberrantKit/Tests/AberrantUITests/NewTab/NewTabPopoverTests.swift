import AppKit
import AberrantCore
@testable import AberrantUI
import SwiftUI
import Testing

@MainActor
struct NewTabPopoverTests {
    private let project = WorkspaceFixtures.aberrant
    private let existing = Tab(
        id: TabID(rawValue: UUID()), project: WorkspaceFixtures.aberrant.id, content: .terminal(TerminalSession())
    )

    private var workspace: WorkspaceState {
        WorkspaceState(
            projects: WorkspaceFixtures.config.projects, tabs: [project.id: [existing]], selectedProject: project.id,
            selectedTab: [project.id: existing.id], theme: WorkspaceFixtures.noctis, themes: ThemeCatalog.defaults
        )
    }

    @Test func showingThePopoverChangesNoWorkspaceState() throws {
        var state = workspace
        let before = state
        let scene = GalleryScene("new-tab-popover-probe", size: CGSize(width: 1440, height: 900)) { _ in
            WorkspaceRootView(
                state: before, config: WorkspaceFixtures.config, dispatch: { _ = reduce(&state, $0) }, onCommand: { _ in },
                newTabOpen: .constant(true), content: { Color.clear }, panel: { EmptyView() }
            )
        }

        let elements = try GalleryLayoutDump.render(scene, theme: .oldestHouse).layout.elements

        #expect(elements.contains { $0.identifier == AccessibilityID.newTabPopover })
        #expect(elements.contains { $0.identifier == AccessibilityID.sidebar })
        #expect(state == before)
    }

    @Test(arguments: [("c", UInt16(8), "claude"), ("x", 7, "codex"), ("t", 17, nil)] as [(String, UInt16, String?)])
    func eachKeyAddsItsSessionToTheCurrentProjectAndDismisses(key: String, keyCode: UInt16, launcher: String?) throws {
        var state = workspace
        var dismissed = false
        let popover = NewTabPopover(
            project: project, launchers: [WorkspaceFixtures.claude, WorkspaceFixtures.codex], shell: "/bin/zsh",
            dispatch: { _ = reduce(&state, $0) }, onDismiss: { dismissed = true }
        )

        #expect(popover.handle(try keyDown(key, keyCode: keyCode)))

        let tabs = state.tabs[project.id] ?? []
        #expect(tabs.count == 2)
        let added = try #require(tabs.last)
        #expect(added.content == .terminal(TerminalSession(launcher: launcher.map(LauncherID.init(rawValue:)))))
        #expect(state.selectedTab[project.id] == added.id)
        #expect(dismissed)
    }

    @Test func escapeDismissesWithoutChangingState() throws {
        var state = workspace
        let before = state
        var dismissed = false
        let popover = NewTabPopover(
            project: project, launchers: [WorkspaceFixtures.claude, WorkspaceFixtures.codex], shell: "zsh",
            dispatch: { _ = reduce(&state, $0) }, onDismiss: { dismissed = true }
        )

        #expect(popover.handle(try keyDown("\u{1b}", keyCode: 53)))

        #expect(dismissed)
        #expect(state == before)
    }

    private func keyDown(_ characters: String, keyCode: UInt16) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
    }
}
