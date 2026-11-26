import ResonantCore
import SwiftUI

public struct SidebarView: View {
    private let projects: [Project]
    private let selectedProject: ProjectID?
    private let onSelect: (ProjectID) -> Void
    private let onAddProject: () -> Void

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
        VStack(alignment: .leading) {
            Text("Projects").font(.caption)
            ForEach(projects, id: \.id) { project in
                ProjectRowView(project: project, isSelected: project.id == selectedProject) { onSelect(project.id) }
            }
            Button("Add Project", action: onAddProject)
        }
        .accessibilityIdentifier(AccessibilityID.sidebar)
    }
}
