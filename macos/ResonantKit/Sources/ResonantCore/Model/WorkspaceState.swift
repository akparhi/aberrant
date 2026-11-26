public struct ThemePair: Equatable, Codable, Sendable {
    public let ghostty: String
    public let claude: String

    public init(ghostty: String, claude: String) {
        self.ghostty = ghostty
        self.claude = claude
    }
}

public struct WorkspaceState: Equatable, Sendable {
    public var projects: [Project]
    public var tabs: [ProjectID: [Tab]]
    public var selectedProject: ProjectID?
    public var selectedTab: [ProjectID: TabID]
    public var panels: [ProjectID: PanelState]
    public var sidebarCollapsed: Bool
    public var theme: ThemePair
    public var themes: [ThemePair]

    public init(
        projects: [Project] = [],
        tabs: [ProjectID: [Tab]] = [:],
        selectedProject: ProjectID? = nil,
        selectedTab: [ProjectID: TabID] = [:],
        panels: [ProjectID: PanelState] = [:],
        sidebarCollapsed: Bool = false,
        theme: ThemePair,
        themes: [ThemePair] = []
    ) {
        self.projects = projects
        self.tabs = tabs
        self.selectedProject = selectedProject
        self.selectedTab = selectedTab
        self.panels = panels
        self.sidebarCollapsed = sidebarCollapsed
        self.theme = theme
        self.themes = themes
    }
}
