public enum LauncherMode: String, Codable, Sendable {
    case initialInput
    case exec
}

public struct Launcher: Equatable, Sendable {
    public let id: LauncherID
    public var name: String
    public var run: String
    public var mode: LauncherMode
    /// Registers the `aberrant-cua` MCP server in the agent's config. Attaching is not consent to use it.
    public var computerUse: Bool

    public init(
        id: LauncherID, name: String, run: String, mode: LauncherMode = .initialInput, computerUse: Bool = true
    ) {
        self.id = id
        self.name = name
        self.run = run
        self.mode = mode
        self.computerUse = computerUse
    }
}

public struct AberrantConfig: Equatable, Sendable {
    public var projects: [Project]
    public var launchers: [Launcher]
    public var themes: [ThemePair]
    public var shortcuts: [String: String]
    public var externalEditor: String?
    public var agents: AgentOverrides

    public init(
        projects: [Project] = [],
        launchers: [Launcher] = [],
        themes: [ThemePair] = [],
        shortcuts: [String: String] = [:],
        externalEditor: String? = nil,
        agents: AgentOverrides = AgentOverrides()
    ) {
        self.agents = agents
        self.projects = projects
        self.launchers = launchers
        self.themes = themes
        self.shortcuts = shortcuts
        self.externalEditor = externalEditor
    }
}
