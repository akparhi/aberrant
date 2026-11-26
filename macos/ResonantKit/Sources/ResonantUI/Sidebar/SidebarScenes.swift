import ResonantCore
import SwiftUI

extension GalleryScene {
    static let sidebarScenes: [GalleryScene] = [
        GalleryScene("sidebar", size: CGSize(width: 540, height: 320)) { _ in
            SidebarGallery()
        }
    ]
}

private struct SidebarGallery: View {
    private let projects = [
        project("context-engineering"), project("athena-web"), project("workspace"),
        project("live-trade"), project("Samsung"),
    ]
    @Environment(\.chromeTheme) private var chrome

    var body: some View {
        HStack(spacing: 20) {
            SidebarView(
                projects: projects, selectedProject: projects.first?.id,
                details: [
                    projects[0].id: .init(tabCount: 3, status: .working),
                    projects[1].id: .init(tabCount: 2, status: .needsInput),
                    projects[2].id: .init(tabCount: 1),
                    projects[3].id: .init(tabCount: 2, status: .working),
                    projects[4].id: .init(tabCount: 0),
                ],
                onSelect: { _ in }, onAddProject: {}
            )
            .frame(width: 260)
            SidebarView(projects: [], selectedProject: nil, onSelect: { _ in }, onAddProject: {})
                .frame(width: 260)
        }
        .background(chrome.background.swiftUIColor)
    }

    private static func project(_ name: String) -> Project {
        Project(id: ProjectID(rawValue: name.lowercased()), name: name,
                cwd: URL(fileURLWithPath: "/workspace/\(name)", isDirectory: true), color: .named("orange"))
    }
}
