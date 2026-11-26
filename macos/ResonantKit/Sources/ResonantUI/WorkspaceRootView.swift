import ResonantCore
import SwiftUI

public struct WorkspaceRootView<Content: View, Panel: View>: View {
    private let state: WorkspaceState
    private let config: ResonantConfig
    private let dispatch: (WorkspaceCommand) -> Void
    private let onCommand: (ResonantCommand) -> Void
    private let onAddProject: () -> Void
    private let content: Content
    private let panel: Panel
    @Environment(\.chromeTheme) private var chrome

    public init(
        state: WorkspaceState, config: ResonantConfig,
        dispatch: @escaping (WorkspaceCommand) -> Void, onCommand: @escaping (ResonantCommand) -> Void,
        onAddProject: @escaping () -> Void = {},
        @ViewBuilder content: () -> Content, @ViewBuilder panel: () -> Panel
    ) {
        self.state = state
        self.config = config
        self.dispatch = dispatch
        self.onCommand = onCommand
        self.onAddProject = onAddProject
        self.content = content()
        self.panel = panel()
    }

    public var body: some View {
        HStack(alignment: .top) {
            sidebar
            VStack(alignment: .leading) {
                HStack {
                    tabStrip
                    Spacer(minLength: 0)
                    ActionButtonsView(launchers: config.launchers, theme: state.theme, iconsOnly: panelOpen,
                                      onCommand: onCommand)
                }
                HStack {
                    content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if panelOpen {
                        panel.accessibilityIdentifier(AccessibilityID.panel)
                    }
                }
            }
        }
        .padding(8)
        .foregroundStyle(chrome.foreground.swiftUIColor)
        .background(chrome.background.swiftUIColor)
        .accessibilityIdentifier(AccessibilityID.workspace)
    }

    private var panelOpen: Bool {
        state.selectedProject.flatMap { state.panels[$0]?.isOpen } ?? false
    }

    @ViewBuilder private var sidebar: some View {
        if state.sidebarCollapsed {
            SidebarRailView(projects: state.projects, selectedProject: state.selectedProject,
                            onSelect: { dispatch(.selectProject($0)) }, onAddProject: onAddProject)
        } else {
            SidebarView(projects: state.projects, selectedProject: state.selectedProject,
                        onSelect: { dispatch(.selectProject($0)) }, onAddProject: onAddProject)
                .frame(width: 110)
        }
    }

    private var tabStrip: some View {
        TabStripView(
            tabs: state.selectedProject.flatMap { state.tabs[$0] } ?? [],
            selectedTab: state.selectedProject.flatMap { state.selectedTab[$0] },
            onSelect: { dispatch(.selectTab($0)) },
            onClose: { dispatch(.closeTab($0, discardEdits: false)) },
            onNewTab: { onCommand(.newTerminal) }
        )
    }
}
