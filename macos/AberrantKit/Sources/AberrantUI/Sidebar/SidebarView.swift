import AberrantCore
import SwiftUI

public struct SidebarView: View {
    /// Expanded width, from the mocks.
    static let width: CGFloat = 288
    /// The titlebar above the sidebar, which the backdrop rises into behind the traffic lights.
    static let titlebarHeight: CGFloat = 38
    /// Space above the first project card, which shows the backdrop's sky, ships and treeline.
    static let cardsTop: CGFloat = 14

    private let projects: [Project]
    private let selectedProject: ProjectID?
    private let details: [ProjectID: ProjectRowView.Details]
    private let onSelect: (ProjectID) -> Void
    private let onAddProject: () -> Void
    private let addingProject: Bool
    private let onSelectPullRequest: (ProjectID, PullRequestRef) -> Void
    private let onRemoveProject: (ProjectID) -> Void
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
        onSelectPullRequest: @escaping (ProjectID, PullRequestRef) -> Void = { _, _ in },
        onRemoveProject: @escaping (ProjectID) -> Void = { _ in }
    ) {
        self.projects = projects
        self.selectedProject = selectedProject
        self.details = details
        self.onSelect = onSelect
        self.onAddProject = onAddProject
        self.addingProject = addingProject
        self.onSelectPullRequest = onSelectPullRequest
        self.onRemoveProject = onRemoveProject
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(projects, id: \.id) { project in
                    ProjectRowView(
                        project: project, isSelected: project.id == selectedProject,
                        details: details[project.id],
                        onSelect: { onSelect(project.id) },
                        onSelectPullRequest: { onSelectPullRequest(project.id, $0) }
                    )
                    .removeProjectMenu(tabCount: details[project.id]?.tabCount ?? 0) { onRemoveProject(project.id) }
                }
                AddProjectRow(open: addingProject, action: onAddProject)
                    .padding(.top, projects.isEmpty ? 0 : 6)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, Self.cardsTop)
        .background(alignment: .top) { PixelBackdrop().offset(y: -Self.titlebarHeight) }
        .background(chrome.surface.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.sidebar)
    }
}

/// The dashed row after the projects that opens the add-project popover, anchored to itself.
private struct AddProjectRow: View {
    let open: Bool
    let action: () -> Void
    @Environment(\.chromeTheme) private var chrome
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(chrome.raised.swiftUIColor, in: RoundedRectangle(cornerRadius: 7))
                Text("Add project")
                    .textStyle(.addProjectRow)
            }
            .foregroundStyle(chrome.mutedForeground.swiftUIColor)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 10)
            .frame(height: 48)
            .background {
                if hovered { RoundedRectangle(cornerRadius: 7).fill(chrome.hover.swiftUIColor) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(chrome.border.swiftUIColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .addProjectAnchor(open: open, cornerRadius: 7)
        .accessibilityLabel("Add Project")
        .help("Add Project")
    }
}

extension View {
    /// The project's right-click menu. Removing only edits the projects file, so it waits until the project has no tabs.
    func removeProjectMenu(tabCount: Int, onRemove: @escaping () -> Void) -> some View {
        contextMenu {
            Button("Remove from aberrant", action: onRemove)
                .disabled(tabCount > 0)
            if tabCount > 0 {
                Text("Close its \(tabCount == 1 ? "tab" : "\(tabCount) tabs") to remove it")
            }
        }
    }
}
