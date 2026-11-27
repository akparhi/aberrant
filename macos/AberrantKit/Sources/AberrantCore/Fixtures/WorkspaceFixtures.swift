import Foundation

public enum WorkspaceFixtures {
    public static let oldestHouse = ThemePair(ghostty: "Oldest House", claude: "Oldest House")
    public static let noctis = ThemePair(ghostty: "Noctis", claude: "Noctis")

    public static let aberrant = Project(
        id: ProjectID(rawValue: "aberrant"),
        name: "Aberrant",
        cwd: URL(fileURLWithPath: "/workspace/aberrant", isDirectory: true),
        color: .named("orange")
    )
    public static let docs = Project(
        id: ProjectID(rawValue: "docs"),
        name: "Docs",
        cwd: URL(fileURLWithPath: "/workspace/docs", isDirectory: true),
        color: .hex("#7A9DFF")
    )
    public static let claude = Launcher(
        id: LauncherID(rawValue: "claude"), name: "Claude", run: "switchboard {claude.flags}"
    )
    public static let codex = Launcher(id: LauncherID(rawValue: "codex"), name: "Codex", run: "codex {codex.flags}")
    public static let pullRequest = PullRequestRef(host: "github.com", repo: "example/aberrant", number: 1287)

    public static let config = AberrantConfig(
        projects: [aberrant, docs],
        launchers: [claude, codex],
        themes: [oldestHouse, noctis],
        shortcuts: ["launch.claude": "shift+super+c", "launch.codex": "shift+super+x"]
    )
    public static let empty = WorkspaceState(theme: oldestHouse)
    public static let emptyProject = WorkspaceState(projects: [docs], selectedProject: docs.id, theme: noctis)

    public static let populated: WorkspaceState = {
        let agentTab = tabID(1)
        let path = RepoPath(rawValue: "Sources/Workspace.swift")
        let session = TerminalSession(
            launcher: claude.id,
            agents: [
                AgentInstance(
                    key: AgentKey(rawValue: "2468:1800000000"),
                    agent: "claude",
                    generation: 2,
                    sessionID: "a3d94150-7c4a-4bb4-b105-928668eb3af0",
                    activity: Activity(status: .working)
                ),
                AgentInstance(
                    key: AgentKey(rawValue: "2469:1800000001"),
                    agent: "codex",
                    generation: 1,
                    sessionID: "01996c6e-af40-731c-8735-52a86fa3764a",
                    activity: Activity(status: .needsInput, unread: true, detail: "Approve running the tests?")
                )
            ],
            pullRequests: [PullRequestLink(ref: pullRequest, url: pullRequestURL, source: .agent)],
            dismissedPullRequests: [PullRequestRef(host: "github.com", repo: "example/aberrant", number: 1286)]
        )
        return WorkspaceState(
            projects: config.projects,
            tabs: [aberrant.id: [
                Tab(id: agentTab, project: aberrant.id, content: .terminal(session), titleOverride: "Right panel"),
                Tab(id: tabID(2), project: aberrant.id, content: .terminal(TerminalSession())),
                Tab(
                    id: tabID(3), project: aberrant.id, content: .file(path), origin: agentTab, hasUnsavedEdits: true
                ),
                Tab(id: tabID(4), project: aberrant.id, content: .diff(path, staged: false), origin: agentTab,
                    isPreview: true),
                Tab(id: tabID(5), project: aberrant.id, content: .pullRequest(pullRequest), origin: agentTab)
            ]],
            selectedProject: aberrant.id,
            selectedTab: [aberrant.id: tabID(3)],
            panels: [aberrant.id: PanelState(isOpen: true, upper: .pullRequests, selectedPullRequest: pullRequest)],
            theme: oldestHouse
        )
    }()

    private static func tabID(_ number: UInt8) -> TabID {
        TabID(rawValue: UUID(uuid: (0, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number)))
    }

    private static var pullRequestURL: URL {
        URL(string: "https://github.com/example/aberrant/pull/1287")!
    }
}
