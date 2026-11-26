import ResonantCore
import SwiftUI

extension GalleryScene {
    static let rootScenes: [GalleryScene] = [
        GalleryScene("root", size: CGSize(width: 1100, height: 450)) { theme in
            RootGallery(theme: theme, panelOpen: false)
        },
        GalleryScene("root-panel-open", size: CGSize(width: 1100, height: 450)) { theme in
            RootGallery(theme: theme, panelOpen: true)
        },
        GalleryScene("root-narrow", size: CGSize(width: 650, height: 450)) { theme in
            RootGallery(theme: theme, panelOpen: false)
        }
    ]
}

private struct RootGallery: View {
    let theme: GalleryTheme
    let panelOpen: Bool

    var body: some View {
        WorkspaceRootView(
            state: workspace, config: WorkspaceFixtures.config, dispatch: { _ in }, onCommand: { _ in },
            content: {
                Text("Tab content")
                    .font(.system(.body, design: .monospaced))
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }, panel: {
                Text("Files")
                    .padding(12)
                    .frame(width: PanelState().width, alignment: .leading)
            }
        )
    }

    private var workspace: WorkspaceState {
        var state = WorkspaceFixtures.populated
        let project = WorkspaceFixtures.resonant.id
        state.tabs[project] = Array(state.tabs[project, default: []].prefix(3))
        state.panels[project] = PanelState(isOpen: panelOpen)
        state.theme = theme == .oldestHouse ? WorkspaceFixtures.oldestHouse : WorkspaceFixtures.noctis
        return state
    }
}
