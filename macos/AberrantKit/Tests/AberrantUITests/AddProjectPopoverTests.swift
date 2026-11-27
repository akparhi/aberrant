import AberrantCore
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

    @Test func editingTheProjectsFileOpensItAsAPinnedEditorTab() throws {
        let project = WorkspaceFixtures.aberrant.id
        let state = WorkspaceState(projects: [WorkspaceFixtures.aberrant], selectedProject: project,
                                   theme: WorkspaceFixtures.noctis, themes: ThemeCatalog.defaults)
        let file = URL(fileURLWithPath: "/tmp/aberrant-home/config/aberrant.json")
        let command = try #require(WorkspaceRootView<EmptyView, EmptyView>.openProjectsFile(file, in: state))
        guard case .open(let target, let content, let pin, _) = command else {
            Issue.record("expected an open command, got \(command)")
            return
        }
        #expect(target == project)
        #expect(content == .file(RepoPath(rawValue: file.path)))
        #expect(pin)
        #expect(RepoPath(rawValue: file.path).url(in: URL(fileURLWithPath: "/elsewhere")) == file)
    }

    private func height(of view: some View) -> CGFloat {
        NSHostingView(rootView: view).fittingSize.height
    }
}
