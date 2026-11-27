import AberrantCore
import SwiftUI

public struct SidebarRailView: View {
    /// Collapsed width: 40 pt items with 6 pt sides.
    static let width: CGFloat = 52

    private let projects: [Project]
    private let selectedProject: ProjectID?
    private let details: [ProjectID: ProjectRowView.Details]
    private let onSelect: (ProjectID) -> Void
    private let onAddProject: () -> Void
    private let addingProject: Bool
    private let onRemoveProject: (ProjectID) -> Void
    @Environment(\.chromeTheme) private var chrome
    @State private var hovered: ProjectID?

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
        onRemoveProject: @escaping (ProjectID) -> Void = { _ in }
    ) {
        self.projects = projects
        self.selectedProject = selectedProject
        self.details = details
        self.onSelect = onSelect
        self.onAddProject = onAddProject
        self.addingProject = addingProject
        self.onRemoveProject = onRemoveProject
    }

    public var body: some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(projects, id: \.id, content: projectButton)
                Button(action: onAddProject) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(chrome.faintForeground.swiftUIColor)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .addProjectAnchor(open: addingProject, cornerRadius: 9)
                .accessibilityLabel("Add Project")
                .help("Add Project")
            }
            .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
        .frame(width: Self.width)
        .background(chrome.surface.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.sidebar)
    }

    private func projectButton(_ project: Project) -> some View {
        let detail = details[project.id]
        let selected = project.id == selectedProject
        let status = detail.flatMap { $0.tabCount > 0 ? $0.status : nil }
        let activity = activityLabel(count: detail?.tabCount, status: status)
        let badge = selected ? chrome.selection : chrome.surface
        let fill = selected ? chrome.selection : hovered == project.id ? chrome.hover : nil
        return Button {
            onSelect(project.id)
        } label: {
            ProjectIconView(project: project, image: detail?.icon, size: 24)
                .frame(width: 40, height: 40)
                .background {
                    if let fill { RoundedRectangle(cornerRadius: 9).fill(fill.swiftUIColor) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let status {
                        StatusIndicatorView(status: status, size: 12)
                            .frame(width: 16, height: 16)
                            .background(badge.swiftUIColor, in: Circle())
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(project.name)
        .accessibilityValue(activity ?? "")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(activity.map { "\(project.name)\n\($0)" } ?? project.name)
        .onHover { inside in
            // Entering the next item can arrive before leaving this one.
            if inside { hovered = project.id } else if hovered == project.id { hovered = nil }
        }
        .removeProjectMenu(tabCount: detail?.tabCount ?? 0) { onRemoveProject(project.id) }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) {
            if selected {
                // Square on the window edge, rounded on the inside: a wider pill with its left end clipped off.
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(chrome.accent.swiftUIColor)
                    .frame(width: 4.5, height: 20)
                    .frame(width: 3, alignment: .trailing)
                    .clipped()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func activityLabel(count: Int?, status: AgentStatus?) -> String? {
        guard let count else { return nil }
        guard let status else { return "No tabs" }
        let label = switch status {
        case .idle: "Idle"
        case .working: "Working"
        case .needsInput: "Needs input"
        }
        return "\(label) · \(count == 1 ? "1 tab" : "\(count) tabs")"
    }
}
