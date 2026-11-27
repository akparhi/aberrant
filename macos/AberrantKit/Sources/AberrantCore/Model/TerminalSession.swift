public struct TerminalSession: Equatable, Sendable {
    public var launcher: LauncherID?
    public var passive: Activity
    public var agents: [AgentInstance]
    public var pullRequests: [PullRequestLink]
    public var dismissedPullRequests: Set<PullRequestRef>
    /// Passed to the launcher's agent as its first prompt when the tab launches. Not persisted.
    public var initialPrompt: String?
    /// The cleaned OSC 0/2 title. Not persisted: the agent or shell sets it again after a restore.
    public var terminalTitle: String?
    /// The agent the raw terminal title marks as running, for a tab typed into rather than launched. Not persisted.
    public var titleAgent: LauncherID?

    public init(
        launcher: LauncherID? = nil,
        passive: Activity = Activity(),
        agents: [AgentInstance] = [],
        pullRequests: [PullRequestLink] = [],
        dismissedPullRequests: Set<PullRequestRef> = [],
        initialPrompt: String? = nil,
        terminalTitle: String? = nil
    ) {
        self.launcher = launcher
        self.passive = passive
        self.agents = agents
        self.pullRequests = pullRequests
        self.dismissedPullRequests = dismissedPullRequests
        self.initialPrompt = initialPrompt
        self.terminalTitle = terminalTitle
    }

    /// The launcher the tab was opened with, else the agent its title shows running.
    public var agentLauncher: LauncherID? { launcher ?? titleAgent }
}
