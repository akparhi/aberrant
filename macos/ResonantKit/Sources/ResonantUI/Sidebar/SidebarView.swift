import ResonantCore
import SwiftUI

public struct SidebarView: View {
    /// Expanded width, from the mocks.
    static let width: CGFloat = 288

    private let projects: [Project]
    private let selectedProject: ProjectID?
    private let details: [ProjectID: ProjectRowView.Details]
    private let onSelect: (ProjectID) -> Void
    private let onAddProject: () -> Void
    private let addingProject: Bool
    private let onSelectPullRequest: (ProjectID, PullRequestRef) -> Void
    @Environment(\.chromeTheme) private var chrome

    public init(
        projects: [Project], selectedProject: ProjectID?,
        onSelect: @escaping (ProjectID) -> Void, onAddProject: @escaping () -> Void
    ) {
        self.init(projects: projects, selectedProject: selectedProject, details: [:],
                  onSelect: onSelect, onAddProject: onAddProject)
    }

    public init(
        projects: [Project], selectedProject: ProjectID?, details: [ProjectID: ProjectRowView.Details],
        onSelect: @escaping (ProjectID) -> Void, onAddProject: @escaping () -> Void, addingProject: Bool = false,
        onSelectPullRequest: @escaping (ProjectID, PullRequestRef) -> Void = { _, _ in }
    ) {
        self.projects = projects
        self.selectedProject = selectedProject
        self.details = details
        self.onSelect = onSelect
        self.onAddProject = onAddProject
        self.addingProject = addingProject
        self.onSelectPullRequest = onSelectPullRequest
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Projects")
                    .textStyle(.sectionHeader)
                    .foregroundStyle(chrome.faintForeground.swiftUIColor)
                Spacer(minLength: 0)
                Button(action: onAddProject) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 23, height: 23)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .addProjectAnchor(open: addingProject, cornerRadius: 5)
                .accessibilityLabel("Add Project")
                .help("Add Project")
            }
            .frame(height: 23)
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(.leading, 20)
            .padding(.trailing, 14)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if projects.isEmpty {
                        Text("No projects")
                            .textStyle(.body)
                            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
                            .padding(.horizontal, 8)
                            .padding(.top, 8)
                    }
                    ForEach(projects, id: \.id) { project in
                        ProjectRowView(
                            project: project, isSelected: project.id == selectedProject,
                            details: details[project.id],
                            onSelect: { onSelect(project.id) },
                            onSelectPullRequest: { onSelectPullRequest(project.id, $0) }
                        )
                    }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 14)
        .background(chrome.surface.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.sidebar)
    }
}
