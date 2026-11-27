import AberrantCore
import SwiftUI

public struct WorkspaceRootView<Content: View, Panel: View>: View {
    private let state: WorkspaceState
    private let config: AberrantConfig
    private let pullRequestStates: [PullRequestRef: PullRequestState]
    private let projectIcons: [ProjectID: Image]
    private let projectPullRequests: [ProjectID: [PullRequest]]
    private let dispatch: (WorkspaceCommand) -> Void
    private let onCommand: (AberrantCommand) -> Void
    private let projectCandidates: () -> [Project]
    private let onAddProject: (URL) -> Void
    private let projectsFile: URL?
    private let content: Content
    private let panel: Panel
    @Environment(\.chromeTheme) private var chrome
    /// The theme the HUD names while it shows; nil once it has faded.
    @State private var themeHUD: ThemePair?
    @Binding private var newTabOpen: Bool
    @State private var addingProject = false
    @State private var candidates: [Project] = []
    private var highlightedCandidate: ProjectID?
    private let titleRowHeight: CGFloat = 38

    public init(
        state: WorkspaceState, config: AberrantConfig,
        pullRequestStates: [PullRequestRef: PullRequestState] = [:],
        projectIcons: [ProjectID: Image] = [:],
        projectPullRequests: [ProjectID: [PullRequest]] = [:],
        dispatch: @escaping (WorkspaceCommand) -> Void, onCommand: @escaping (AberrantCommand) -> Void,
        projectCandidates: @escaping () -> [Project] = { [] }, onAddProject: @escaping (URL) -> Void = { _ in },
        projectsFile: URL? = nil,
        showsThemeHUD: Bool = false,
        newTabOpen: Binding<Bool> = .constant(false),
        @ViewBuilder content: () -> Content, @ViewBuilder panel: () -> Panel
    ) {
        self.state = state
        self.config = config
        self.pullRequestStates = pullRequestStates
        self.projectIcons = projectIcons
        self.projectPullRequests = projectPullRequests
        self.dispatch = dispatch
        self.onCommand = onCommand
        self.projectCandidates = projectCandidates
        self.onAddProject = onAddProject
        self.projectsFile = projectsFile
        self.content = content()
        self.panel = panel()
        _themeHUD = State(initialValue: showsThemeHUD ? state.theme : nil)
        _newTabOpen = newTabOpen
    }

    /// Opens the add-project popover over `candidates`, as a click on + does, for gallery scenes.
    init(
        state: WorkspaceState, config: AberrantConfig, projectIcons: [ProjectID: Image] = [:],
        addingProjectOver candidates: [Project], highlighting highlighted: ProjectID? = nil,
        @ViewBuilder content: () -> Content, @ViewBuilder panel: () -> Panel
    ) {
        self.init(state: state, config: config, projectIcons: projectIcons, dispatch: { _ in }, onCommand: { _ in },
                  projectsFile: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".config/aberrant/aberrant.json"),
                  content: content, panel: panel)
        _addingProject = State(initialValue: true)
        _candidates = State(initialValue: candidates)
        highlightedCandidate = highlighted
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
                    .overlay(alignment: .top) { themeHUDOverlay }
                    .anchorPreference(key: ContentAreaAnchor.self, value: .bounds) { $0 }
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
        .overlayPreferenceValue(AddProjectAnchor.self, addProjectPopover)
        .overlayPreferenceValue(ContentAreaAnchor.self, newTabPopover)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.workspace)
        .onChange(of: state.theme) { theme in themeHUD = theme }
        .task(id: themeHUD) {
            guard themeHUD != nil, (try? await Task.sleep(nanoseconds: ThemeHUDView.duration)) != nil else { return }
            withAnimation(.easeOut(duration: 0.3)) { themeHUD = nil }
        }
    }

    /// A theme change names the new theme for 1.5 s, then fades; another change restarts the clock (mock c4F9HF).
    @ViewBuilder private var themeHUDOverlay: some View {
        if let themeHUD {
            ThemeHUDView(current: themeHUD, themes: state.themes)
                .padding(.top, 34)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }

    /// Floats where the theme HUD does, over the current tab; a click anywhere outside it dismisses it.
    @ViewBuilder private func newTabPopover(_ anchor: Anchor<CGRect>?) -> some View {
        if newTabOpen, let anchor, let project = state.projects.first(where: { $0.id == state.selectedProject }),
           !state.tabs[project.id, default: []].isEmpty {
            GeometryReader { proxy in
                let area = proxy[anchor]
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { newTabOpen = false }
                    NewTabPopover(project: project, launchers: config.launchers, shell: loginShell, dispatch: dispatch,
                                  onDismiss: { newTabOpen = false })
                        .fixedSize()
                        .offset(x: area.midX - NewTabPopover.width / 2, y: area.minY + 34)
                }
            }
        }
    }

    /// Hangs from the + button's bottom-right corner, overlapping it as the mock draws it. A click outside closes it.
    @ViewBuilder private func addProjectPopover(_ anchor: Anchor<CGRect>?) -> some View {
        if addingProject, let anchor {
            GeometryReader { proxy in
                let button = proxy[anchor]
                ZStack(alignment: .topLeading) {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { addingProject = false }
                    AddProjectPopover(
                        projects: state.projects + candidates, openProjects: Set(state.projects.map(\.id)),
                        icons: projectIcons, highlighted: highlightedCandidate,
                        projectsFile: projectsFile,
                        onEditProjectsFile: { file in
                            addingProject = false
                            Self.openProjectsFile(file, in: state).map(dispatch)
                        },
                        onAdd: { folder in
                            addingProject = false
                            onAddProject(folder)
                        },
                        onCancel: { addingProject = false }
                    )
                    .fixedSize()
                    .offset(x: button.maxX - 10, y: button.maxY - 1)
                }
            }
        }
    }

    /// Opens the projects file as an editor tab in the selected project; it lives outside every project, so its path is absolute.
    static func openProjectsFile(_ file: URL, in state: WorkspaceState) -> WorkspaceCommand? {
        guard let project = state.selectedProject ?? state.projects.first?.id else { return nil }
        return .open(project, .file(RepoPath(rawValue: file.path)), pin: true, origin: nil)
    }

    private func toggleAddProject() {
        if !addingProject { candidates = projectCandidates() }
        addingProject.toggle()
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            if state.sidebarCollapsed { expandSidebarButton }
            tabStrip
                .layoutPriority(2)
            Spacer(minLength: 0)
            ActionButtonsView(launchers: config.launchers, theme: state.theme, panelOpen: panelOpen,
                              themeCycling: themeHUD != nil, onCommand: onCommand)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
        }
        .padding(.leading, state.sidebarCollapsed ? 20 : 0)
        .padding(.trailing, 10)
        .frame(height: titleRowHeight)
        .background(chrome.surface.swiftUIColor)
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
                            onSelect: { dispatch(.selectProject($0)) }, onAddProject: toggleAddProject,
                            addingProject: addingProject, onRemoveProject: { dispatch(.removeProject($0)) })
                .frame(width: SidebarRailView.width)
        } else {
            SidebarView(projects: state.projects, selectedProject: state.selectedProject, details: projectDetails,
                        onSelect: { dispatch(.selectProject($0)) }, onAddProject: toggleAddProject,
                        addingProject: addingProject, onSelectPullRequest: showPullRequest,
                        onRemoveProject: { dispatch(.removeProject($0)) })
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

    /// The collapsed rail is too narrow for the toggle, so the tab strip leads with it.
    private var expandSidebarButton: some View {
        Button { dispatch(.toggleSidebar) } label: {
            Image(systemName: "rectangle.lefthalf.filled")
                .font(.system(size: 13))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(chrome.faintForeground.swiftUIColor)
        .accessibilityLabel("Expand Sidebar")
        .help("Expand Sidebar")
    }

    private var projectDetails: [ProjectID: ProjectRowView.Details] {
        Dictionary(state.projects.map { project in
            let tabs = state.tabs[project.id] ?? []
            return (project.id, ProjectRowView.Details(
                tabCount: tabs.count, status: projectStatus(tabs), icon: projectIcons[project.id],
                pullRequests: projectPullRequests[project.id] ?? []
            ))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Opens the panel's viewer on a sidebar chip's pull request, selecting first a tab that links it when the
    /// active session does not.
    private func showPullRequest(_ project: ProjectID, _ ref: PullRequestRef) {
        dispatch(.selectProject(project))
        let links = { (tab: AberrantCore.Tab) -> Bool in
            guard case .terminal(let session) = tab.content else { return false }
            return session.pullRequests.contains { $0.ref == ref }
        }
        let tabs = state.tabs[project] ?? []
        let active = activeSession(state, project).flatMap { id in tabs.first { $0.id == id } }
        if active.map(links) != true, let tab = tabs.first(where: links) { dispatch(.selectTab(tab.id)) }
        dispatch(.setPanelOpen(project, true))
        dispatch(.setUpperMode(project, .pullRequests))
        dispatch(.selectPullRequest(project, ref))
    }

    /// One strip per project stays alive behind the selected one: rebuilding a project's tabs on every switch cost
    /// most of a frame. Only the selected strip sizes the row, takes clicks, or reaches accessibility.
    private var tabStrip: some View {
        let selectedIndex = state.projects.firstIndex { $0.id == state.selectedProject }
        return SelectedChildLayout(selectedIndex: selectedIndex) {
            ForEach(Array(state.projects.enumerated()), id: \.element.id) { index, project in
                let isSelected = index == selectedIndex
                tabStrip(for: project.id)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
            }
        }
    }

    private func tabStrip(for project: ProjectID) -> some View {
        TabStripView(
            tabs: state.tabs[project] ?? [],
            selectedTab: state.selectedTab[project],
            projectColors: Dictionary(state.projects.map { ($0.id, $0.color) }, uniquingKeysWith: { first, _ in first }),
            pullRequestStates: pullRequestStates,
            onSelect: { dispatch(.selectTab($0)) },
            onClose: { dispatch(.closeTab($0, discardEdits: false)) },
            onNewTab: { onCommand(.newTerminal) }
        )
    }
}

/// Sizes to the selected subview alone and stacks the rest on it at the same size; with none selected, takes no space.
private struct SelectedChildLayout: Layout {
    let selectedIndex: Int?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let selectedIndex, subviews.indices.contains(selectedIndex) else { return .zero }
        return subviews[selectedIndex].sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}

/// The content area's bounds, which the new-tab popover centres on.
private struct ContentAreaAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
