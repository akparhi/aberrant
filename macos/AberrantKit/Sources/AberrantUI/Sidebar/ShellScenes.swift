import AppKit
import AberrantCore
import SwiftUI

extension GalleryScene {
    static let shellScenes: [GalleryScene] = [
        GalleryScene("shell-stubs", size: CGSize(width: 880, height: 410)) { theme in
            ShellStubsGallery(theme: theme)
        }
    ]
}

private struct ShellStubsGallery: View {
    let theme: GalleryTheme
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkspaceRootView(
                state: workspace, config: WorkspaceFixtures.config, dispatch: { _ in }, onCommand: { _ in },
                content: {
                    Text("Tab content").frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(chrome.surface.swiftUIColor)
                }, panel: {
                    Text("Right panel").frame(width: 130, height: 110)
                        .background(chrome.surface.swiftUIColor)
                }
            )
            .frame(height: 162)

            HStack(alignment: .top, spacing: 20) {
                SidebarRailView(projects: workspace.projects, selectedProject: workspace.selectedProject,
                                onSelect: { _ in }, onAddProject: {})
                VStack(alignment: .leading, spacing: 12) {
                    AddProjectPopover(onAdd: { _ in }, onCancel: {})
                    HStack(spacing: 10) {
                        StatusIndicatorView(status: .idle)
                        StatusIndicatorView(status: .working)
                        StatusIndicatorView(status: .needsInput)
                    }
                    ActionButtonsView(launchers: WorkspaceFixtures.config.launchers, theme: workspace.theme,
                                      iconsOnly: false, onCommand: { _ in })
                        .modifier(ShortcutTooltip(menuItem: NSMenuItem(title: "Launch", action: nil, keyEquivalent: "")))
                }
                AberrantPaletteView(config: WorkspaceFixtures.config, onCommand: { _ in })
            }
        }
        .padding(16)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.surface.swiftUIColor)
    }

    private var workspace: WorkspaceState {
        var state = WorkspaceFixtures.populated
        state.theme = theme == .oldestHouse ? WorkspaceFixtures.oldestHouse : WorkspaceFixtures.noctis
        return state
    }
}
