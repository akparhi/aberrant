public struct TerminalSession: Equatable, Sendable {
    public var launcher: LauncherID?
    public var passive: Activity
    public var agents: [AgentInstance]
    public var pullRequests: [PullRequestLink]
    public var dismissedPullRequests: Set<PullRequestRef>
    /// Passed to the launcher's agent as its first prompt when the tab launches. Not persisted.
    public var initialPrompt: String?

    public init(
        launcher: LauncherID? = nil,
        passive: Activity = Activity(),
        agents: [AgentInstance] = [],
        pullRequests: [PullRequestLink] = [],
        dismissedPullRequests: Set<PullRequestRef> = [],
        initialPrompt: String? = nil
    ) {
        self.launcher = launcher
        self.passive = passive
        self.agents = agents
        self.pullRequests = pullRequests
        self.dismissedPullRequests = dismissedPullRequests
        self.initialPrompt = initialPrompt
    }
}
