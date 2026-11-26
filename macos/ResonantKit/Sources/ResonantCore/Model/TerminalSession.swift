public struct TerminalSession: Equatable, Sendable {
    public var launcher: LauncherID?
    public var passive: Activity
    public var agents: [AgentInstance]
    public var pullRequests: [PullRequestLink]
    public var dismissedPullRequests: Set<PullRequestRef>

    public init(
        launcher: LauncherID? = nil,
        passive: Activity = Activity(),
        agents: [AgentInstance] = [],
        pullRequests: [PullRequestLink] = [],
        dismissedPullRequests: Set<PullRequestRef> = []
    ) {
        self.launcher = launcher
        self.passive = passive
        self.agents = agents
        self.pullRequests = pullRequests
        self.dismissedPullRequests = dismissedPullRequests
    }
}
