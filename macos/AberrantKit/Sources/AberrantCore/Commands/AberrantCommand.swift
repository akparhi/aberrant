public enum AberrantCommand: Hashable, Sendable {
    case newTab
    case newTerminal
    case launch(LauncherID)
    case closeTab
    case closeOtherTabs
    case closeTabsToRight
    case nextTab
    case previousTab
    case selectTab(Int)
    case nextProject
    case previousProject
    case selectProject(Int)
    case toggleSidebar
    case togglePanel
    case showFiles
    case showChanges
    case cycleTheme
    case commandPalette
    case openInEditor
    case openProjectInEditor

    public var id: String {
        switch self {
        case .newTab: "newTab"
        case .newTerminal: "newTerminal"
        case .launch(let launcher): "launch.\(launcher.rawValue)"
        case .closeTab: "closeTab"
        case .closeOtherTabs: "closeOtherTabs"
        case .closeTabsToRight: "closeTabsToRight"
        case .nextTab: "nextTab"
        case .previousTab: "previousTab"
        case .selectTab(let position): "selectTab.\(position)"
        case .nextProject: "nextProject"
        case .previousProject: "previousProject"
        case .selectProject(let position): "selectProject.\(position)"
        case .toggleSidebar: "toggleSidebar"
        case .togglePanel: "togglePanel"
        case .showFiles: "showFiles"
        case .showChanges: "showChanges"
        case .cycleTheme: "cycleTheme"
        case .commandPalette: "commandPalette"
        case .openInEditor: "openInEditor"
        case .openProjectInEditor: "openProjectInEditor"
        }
    }

    public static func all(in config: AberrantConfig) -> [Self] {
        [.newTab, .newTerminal] + config.launchers.map { .launch($0.id) } + [
            .closeTab, .closeOtherTabs, .closeTabsToRight, .nextTab, .previousTab, .nextProject, .previousProject,
            .toggleSidebar, .togglePanel, .showFiles, .showChanges, .cycleTheme, .commandPalette,
            .openInEditor, .openProjectInEditor
        ] + (1...9).map(Self.selectTab) + (1...9).map(Self.selectProject)
    }
}
