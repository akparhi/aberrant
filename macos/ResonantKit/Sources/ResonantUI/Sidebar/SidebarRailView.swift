import ResonantCore
import SwiftUI

public struct SidebarRailView: View {
    private let projects: [Project]
    private let selectedProject: ProjectID?
    private let onSelect: (ProjectID) -> Void
    private let onAddProject: () -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(
        projects: [Project], selectedProject: ProjectID?,
        onSelect: @escaping (ProjectID) -> Void, onAddProject: @escaping () -> Void
    ) {
        self.projects = projects
        self.selectedProject = selectedProject
        self.onSelect = onSelect
        self.onAddProject = onAddProject
    }

    public var body: some View {
        VStack {
            ForEach(projects, id: \.id) { project in
                Button {
                    onSelect(project.id)
                } label: {
                    ProjectIconView(project: project)
                        .padding(4)
                        .background(project.id == selectedProject ? chrome.selection.swiftUIColor : chrome.surface.swiftUIColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(project.name)
                .help(project.name)
            }
            Button("+", action: onAddProject).accessibilityLabel("Add Project")
        }
        .accessibilityIdentifier(AccessibilityID.sidebar)
    }
}
