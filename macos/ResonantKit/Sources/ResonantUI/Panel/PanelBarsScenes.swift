import ResonantCore
import SwiftUI

extension GalleryScene {
    static let panelBarsScenes: [GalleryScene] = [
        GalleryScene("panel-bars", size: CGSize(width: 680, height: 180)) { _ in
            HStack(alignment: .top, spacing: 16) {
                PanelBarsFixture(hasSession: true)
                PanelBarsFixture(hasSession: false)
            }
            .padding(12)
        },
    ]
}

private struct PanelBarsFixture: View {
    let hasSession: Bool
    private let project = WorkspaceFixtures.resonant.id
    @Environment(\.chromeTheme) private var chrome
    @State private var workspace = WorkspaceFixtures.populated

    var body: some View {
        let state = fixtureState
        let status = GitFixtures.status
        let changedFileCount = Set(status.staged.map(\.path) + status.unstaged.map(\.path)).count
        VStack(alignment: .leading, spacing: 0) {
            Text(hasSession ? "File tab with a linked session" : "No active session")
                .textStyle(.caption)
                .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                .padding(8)
            AreaModeBar(workspace: state, project: project, changedFileCount: changedFileCount) { mode in
                _ = reduce(&workspace, .setUpperMode(project, mode))
            }
            .panelHeaderRow()
            PanelLoader(isCollapsed: !hasSession) {
                Text("Upper area content")
                    .textStyle(.caption)
                    .padding(8)
            }
            PanelDivider()
            AreaModeBar(selection: state.panels[project]?.lower ?? .todos,
                        todos: hasSession ? .available(TodoFixtures.published) : .empty) { mode in
                _ = reduce(&workspace, .setLowerMode(project, mode))
            }
            .panelHeaderRow()
        }
        .background(chrome.surface.swiftUIColor)
    }

    private var fixtureState: WorkspaceState {
        var state = workspace
        if !hasSession {
            state.selectedTab[project] = nil
        }
        return state
    }
}
