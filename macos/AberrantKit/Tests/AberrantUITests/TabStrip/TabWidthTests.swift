import AppKit
import AberrantCore
@testable import AberrantUI
import SwiftUI
import Testing

/// design-decisions.md "Tab width is stable": selection and hover never change a tab's width.
@MainActor
struct TabWidthTests {
    private let tabs: [String: AberrantCore.Tab] = [
        "idle": Self.tab(1, .terminal(TerminalSession(launcher: WorkspaceFixtures.claude.id)), title: "Claude · plan"),
        "working": Self.tab(2, .terminal(TerminalSession(launcher: WorkspaceFixtures.codex.id,
                                                       passive: Activity(status: .working))), title: "Codex · review"),
        "unsaved": Self.tab(3, .file(RepoPath(rawValue: "README.md")), unsaved: true),
        "preview": Self.tab(4, .file(RepoPath(rawValue: "Sources/TabStripView.swift")), preview: true),
    ]

    @Test(arguments: ["idle", "working", "unsaved", "preview"])
    func widthIgnoresSelectionAndHover(_ name: String) throws {
        let tab = try #require(tabs[name])
        let widths = [(false, false), (true, false), (false, true), (true, true)].map { selected, hovered in
            width(tab, isSelected: selected, isHovered: hovered)
        }
        print("tab-width \(name): \(widths)")
        #expect(Set(widths).count == 1, "\(name) tab width (inactive, selected, hovered, both): \(widths)")
    }

    @Test func slotIsReservedWithoutStatus() throws {
        let idle = Self.tab(5, .terminal(TerminalSession(launcher: WorkspaceFixtures.codex.id)), title: "Codex · review")
        let working = try #require(tabs["working"])
        #expect(width(idle, isSelected: false, isHovered: false) == width(working, isSelected: false, isHovered: false),
                "An idle tab keeps room for the status indicator and close button")
    }

    private func width(_ tab: AberrantCore.Tab, isSelected: Bool, isHovered: Bool) -> CGFloat {
        let view = TabItemView(tab: tab, isSelected: isSelected, isHovered: isHovered, onSelect: {}, onClose: {})
            .environment(\.chromeTheme, GalleryTheme.oldestHouse.chrome)
        return NSHostingView(rootView: view).fittingSize.width
    }

    private static func tab(_ number: UInt8, _ content: AberrantCore.TabContent, title: String? = nil,
                            preview: Bool = false, unsaved: Bool = false) -> AberrantCore.Tab {
        AberrantCore.Tab(
            id: TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0x50, number))),
            project: WorkspaceFixtures.aberrant.id, content: content, titleOverride: title,
            isPreview: preview, hasUnsavedEdits: unsaved
        )
    }
}
