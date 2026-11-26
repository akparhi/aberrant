import ResonantCore
import SwiftUI

public struct SidebarView: View {
    private let projects: [Project]
    private let selectedProject: ProjectID?
    private let details: [ProjectID: ProjectRowView.Details]
    private let onSelect: (ProjectID) -> Void
    private let onAddProject: () -> Void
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
        onSelect: @escaping (ProjectID) -> Void, onAddProject: @escaping () -> Void,
        onSelectPullRequest: @escaping (ProjectID, PullRequestRef) -> Void = { _, _ in }
    ) {
        self.projects = projects
        self.selectedProject = selectedProject
        self.details = details
        self.onSelect = onSelect
        self.onAddProject = onAddProject
        self.onSelectPullRequest = onSelectPullRequest
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Projects").font(.system(size: 12))
                Spacer(minLength: 0)
                Button(action: onAddProject) {
                    Text("+")
                        .font(.system(size: 16))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Project")
                .help("Add Project")
            }
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .padding(.leading, 8)
            .padding(.trailing, 2)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if projects.isEmpty {
                        Text("No projects")
                            .font(.system(size: 12))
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
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .background(chrome.surface.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.sidebar)
    }
}
