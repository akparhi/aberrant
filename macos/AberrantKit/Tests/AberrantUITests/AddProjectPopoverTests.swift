import AppKit
@testable import AberrantUI
import SwiftUI
import Testing

@MainActor
struct AddProjectPopoverTests {
    @Test func withoutProjectsThePopoverIsOnlyTheSearchRow() {
        #expect(height(of: AddProjectPopover(onAdd: { _ in }, onCancel: {})) == 42)
    }

    @Test func withProjectsTheListAndFooterFollowTheSearchRow() {
        let popover = AddProjectPopover(projects: SidebarFixtures.projects, openProjects: [],
                                        onAdd: { _ in }, onCancel: {})
        #expect(height(of: popover) > 42 + 36)
    }

    private func height(of view: some View) -> CGFloat {
        NSHostingView(rootView: view).fittingSize.height
    }
}
