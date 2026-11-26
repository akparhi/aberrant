import ResonantCore
import SwiftUI

public struct WorkspaceRootView<Content: View, Panel: View>: View {
    private let state: WorkspaceState
    private let config: ResonantConfig
    private let pullRequestStates: [PullRequestRef: PullRequestState]
    private let projectIcons: [ProjectID: Image]
    private let dispatch: (WorkspaceCommand) -> Void
    private let onCommand: (ResonantCommand) -> Void
    private let onAddProject: () -> Void
    private let content: Content
    private let panel: Panel
    @Environment(\.chromeTheme) private var chrome
    private let titleRowHeight: CGFloat = 38

    public init(
        state: WorkspaceState, config: ResonantConfig,
        pullRequestStates: [PullRequestRef: PullRequestState] = [:],
        projectIcons: [ProjectID: Image] = [:],
        dispatch: @escaping (WorkspaceCommand) -> Void, onCommand: @escaping (ResonantCommand) -> Void,
        onAddProject: @escaping () -> Void = {},
        @ViewBuilder content: () -> Content, @ViewBuilder panel: () -> Panel
    ) {
        self.state = state
        self.config = config
        self.pullRequestStates = pullRequestStates
        self.projectIcons = projectIcons
        self.dispatch = dispatch
        self.onCommand = onCommand
        self.onAddProject = onAddProject
        self.content = content()
        self.panel = panel()
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 0) {
            sidebar
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, titleRowHeight)
                .background(chrome.surface.swiftUIColor)
                .overlay(alignment: .trailing) { verticalBorder }
                .overlay(alignment: .topTrailing) {
                    if !state.sidebarCollapsed { toggleSidebarButton }
                }

            VStack(spacing: 0) {
                titleRow
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay { emptyProject }
            }

            if panelOpen {
                panel
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(chrome.surface.swiftUIColor)
                    .overlay(alignment: .leading) { verticalBorder }
                    .accessibilityIdentifier(AccessibilityID.panel)
            }
        }
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.workspace)
    }

    /// Tabs take their width first, so the buttons keep labels only when every tab fits beside them.
    /// Only the buttons sit in `ViewThatFits`: each candidate builds its own subtree, and a project switch rebuilds the tabs.
    private var titleRow: some View {
        HStack(spacing: 8) {
            tabStrip
                .layoutPriority(2)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                if !panelOpen {
                    actionButtons(iconsOnly: false)
                }
                actionButtons(iconsOnly: true)
            }
            .layoutPriority(1)
        }
        .padding(.trailing, 10)
        .frame(height: titleRowHeight)
        .background(chrome.surface.swiftUIColor)
    }

    private func actionButtons(iconsOnly: Bool) -> some View {
        ActionButtonsView(launchers: config.launchers, theme: state.theme, iconsOnly: iconsOnly,
                          panelOpen: panelOpen, onCommand: onCommand)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var verticalBorder: some View {
        Rectangle().fill(chrome.border.swiftUIColor).frame(width: 1)
    }

    @ViewBuilder private var emptyProject: some View {
        if let project = state.projects.first(where: { $0.id == state.selectedProject }),
           state.tabs[project.id, default: []].isEmpty {
            EmptyProjectView(project: project, launchers: config.launchers, shell: loginShell, onCommand: onCommand)
        }
    }

    private var loginShell: String {
        URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "zsh").lastPathComponent
    }

    private var panelOpen: Bool {
        state.selectedProject.flatMap { state.panels[$0]?.isOpen } ?? false
    }

    @ViewBuilder private var sidebar: some View {
        if state.sidebarCollapsed {
            SidebarRailView(projects: state.projects, selectedProject: state.selectedProject, details: projectDetails,
                            onSelect: { dispatch(.selectProject($0)) }, onAddProject: onAddProject)
                .frame(width: 72)
        } else {
            SidebarView(projects: state.projects, selectedProject: state.selectedProject, details: projectDetails,
                        onSelect: { dispatch(.selectProject($0)) }, onAddProject: onAddProject)
                .frame(width: SidebarView.width, alignment: .leading)
        }
    }

    private var toggleSidebarButton: some View {
        Button { dispatch(.toggleSidebar) } label: {
            Image(systemName: "rectangle.lefthalf.filled")
                .font(.system(size: 12))
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(chrome.faintForeground.swiftUIColor)
        .accessibilityLabel("Toggle Sidebar")
        .help("Toggle Sidebar")
        .padding(.top, 11)
        .padding(.trailing, 14)
    }

    private var projectDetails: [ProjectID: ProjectRowView.Details] {
        Dictionary(state.projects.map { project in
            let tabs = state.tabs[project.id] ?? []
            return (project.id, ProjectRowView.Details(
                tabCount: tabs.count, status: projectStatus(tabs), icon: projectIcons[project.id]
            ))
        }, uniquingKeysWith: { first, _ in first })
    }

    private var tabStrip: some View {
        TabStripView(
            tabs: state.selectedProject.flatMap { state.tabs[$0] } ?? [],
            selectedTab: state.selectedProject.flatMap { state.selectedTab[$0] },
            projectColors: Dictionary(state.projects.map { ($0.id, $0.color) }, uniquingKeysWith: { first, _ in first }),
            pullRequestStates: pullRequestStates,
            onSelect: { dispatch(.selectTab($0)) },
            onClose: { dispatch(.closeTab($0, discardEdits: false)) },
            onNewTab: { onCommand(.newTerminal) }
        )
    }
}
