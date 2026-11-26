import ResonantCore
import SwiftUI

extension GalleryScene {
    /// The rail as Ix2xk draws it, beside the add-project popover as yoMDo draws it.
    static let sidebarRailScenes: [GalleryScene] = [
        GalleryScene("sidebar-rail", size: CGSize(width: 480, height: 420)) { _ in
            SidebarRailGallery()
        }
    ]
}

private struct SidebarRailGallery: View {
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        let projects = SidebarFixtures.projects
        let details = SidebarFixtures.details()
        HStack(alignment: .top, spacing: 24) {
            SidebarRailView(
                projects: projects, selectedProject: projects.first?.id,
                details: details, onSelect: { _ in }, onAddProject: {}
            )
            .padding(.top, 38)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(chrome.surface.swiftUIColor)
            AddProjectPopover(projects: projects, openProjects: Set(projects.prefix(3).map(\.id)),
                              icons: details.compactMapValues(\.icon), highlighted: projects[3].id,
                              onAdd: { _ in }, onCancel: {})
                .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.background.swiftUIColor)
    }
}
