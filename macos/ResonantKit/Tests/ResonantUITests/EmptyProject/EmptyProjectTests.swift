import AppKit
import ResonantCore
@testable import ResonantUI
import SwiftUI
import Testing

@MainActor
struct EmptyProjectTests {
    private let project = Project(
        id: ProjectID(rawValue: "samsung"), name: "Samsung",
        cwd: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Projects/Samsung"), color: .hex("#5B7FC9")
    )

    @Test func offersEachLauncherThenShellWithProgramAndAbbreviatedPath() {
        let view = EmptyProjectView(
            project: project, launchers: [WorkspaceFixtures.claude, WorkspaceFixtures.codex], shell: "/bin/zsh"
        ) { _ in }
        #expect(view.options.map(\.label) == ["Claude", "Codex", "Shell"])
        #expect(view.options.map(\.detail) == [
            "switchboard in ~/Projects/Samsung", "codex in ~/Projects/Samsung", "zsh in ~/Projects/Samsung",
        ])
    }

    /// Row centres come from mock y2L7bH: three 52 pt rows, 4 pt apart, in a box centred in the 1180x862 area.
    @Test func clickingEachRowDispatchesItsCommand() async throws {
        var commands: [ResonantCommand] = []
        let view = EmptyProjectView(
            project: project, launchers: [WorkspaceFixtures.claude, WorkspaceFixtures.codex], shell: "zsh"
        ) { commands.append($0) }
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 862), styleMask: .borderless,
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
        window.orderBack(nil)
        defer { window.close() }

        for rowCentreFromTop in [409.0, 465, 521] {
            try await click(NSPoint(x: 590, y: 862 - rowCentreFromTop), in: window)
        }
        #expect(commands == [
            .launch(WorkspaceFixtures.claude.id), .launch(WorkspaceFixtures.codex.id), .newTerminal,
        ])
    }

    private func click(_ location: NSPoint, in window: NSWindow) async throws {
        window.contentView?.layoutSubtreeIfNeeded()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            window.sendEvent(event)
        }
        await Task.yield()
    }
}
