import ResonantCore
import SwiftUI

extension GalleryScene {
    static let sidebarRailScenes: [GalleryScene] = [
        GalleryScene("sidebar-rail", size: CGSize(width: 490, height: 360)) { _ in
            SidebarRailGallery()
        }
    ]
}

private struct SidebarRailGallery: View {
    private let projects = [
        project("context-engineering"), project("athena-web"), project("workspace"),
        project("live-trade"), project("Samsung"),
    ]
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            SidebarRailView(
                projects: projects, selectedProject: projects.first?.id,
                details: [
                    projects[0].id: .init(tabCount: 3, status: .working),
                    projects[1].id: .init(tabCount: 2, status: .needsInput),
                    projects[2].id: .init(tabCount: 1),
                    projects[3].id: .init(tabCount: 2, status: .working),
                    projects[4].id: .init(tabCount: 1),
                ], onSelect: { _ in }, onAddProject: {}
            )
            AddProjectPopover(projects: projects, openProjects: Set(projects.prefix(3).map(\.id)),
                              onAdd: { _ in }, onCancel: {})
                .clipShape(.rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.border.swiftUIColor) }
                .padding(.top, 34)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(chrome.background.swiftUIColor)
    }

    private static func project(_ name: String) -> Project {
        Project(id: ProjectID(rawValue: name.lowercased()), name: name,
                cwd: URL(fileURLWithPath: "/workspace/\(name)", isDirectory: true), color: .named("orange"))
    }
}
