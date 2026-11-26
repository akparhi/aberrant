public enum LauncherMode: String, Codable, Sendable {
    case initialInput
    case exec
}

public struct Launcher: Equatable, Sendable {
    public let id: LauncherID
    public var name: String
    public var run: String
    public var mode: LauncherMode

    public init(id: LauncherID, name: String, run: String, mode: LauncherMode = .initialInput) {
        self.id = id
        self.name = name
        self.run = run
        self.mode = mode
    }
}

public struct ResonantConfig: Equatable, Sendable {
    public var projects: [Project]
    public var launchers: [Launcher]
    public var themes: [ThemePair]
    public var shortcuts: [String: String]
    public var externalEditor: String?

    public init(
        projects: [Project] = [],
        launchers: [Launcher] = [],
        themes: [ThemePair] = [],
        shortcuts: [String: String] = [:],
        externalEditor: String? = nil
    ) {
        self.projects = projects
        self.launchers = launchers
        self.themes = themes
        self.shortcuts = shortcuts
        self.externalEditor = externalEditor
    }
}
