public enum WorkspaceCommand: Sendable {
    case configReloaded(AberrantConfig)
    case selectProject(ProjectID)
    case newTab(ProjectID, TabContent, id: TabID)
    /// Replaces a chooser tab with `content` under the new `id`, in the chooser's place.
    case choose(TabID, TabContent, id: TabID)
    /// A nil `origin` makes the panel's active session at open time the new tab's origin (D36).
    case open(ProjectID, TabContent, pin: Bool, origin: TabID?)
    case pinTab(TabID)
    case setUnsavedEdits(TabID, Bool)
    case selectTab(TabID)
    case closeTab(TabID, discardEdits: Bool)
    case closeOtherTabs(TabID)
    case closeTabsToRight(TabID)
    case moveTab(TabID, toIndex: Int)
    case renameTab(TabID, String?)
    case signal(TabID, AgentKey?, StatusSignal)
    /// A surface in the tab set its title; the raw OSC 0/2 text, cleaned by the reducer.
    case setTerminalTitle(TabID, String)
    case agentEvent(TabID, AgentEvent)
    case linkPullRequest(TabID, PullRequestLink)
    case unlinkPullRequest(TabID, PullRequestRef, byUser: Bool)
    case syncBranchLinks(TabID, [PullRequestLink])
    case setPanelOpen(ProjectID, Bool)
    case setUpperMode(ProjectID, UpperMode)
    case setPanelSplit(ProjectID, Double)
    case setPanelWidth(ProjectID, Double)
    case selectPullRequest(ProjectID, PullRequestRef?)
    /// Stages the changes, or unstages them when `staged` is false. Paths are relative to the project's worktree.
    case setStaged(ProjectID, [GitChange], staged: Bool)
    /// Drops a project with no tabs from the workspace and its projects file; refused while it has tabs.
    case removeProject(ProjectID)
    case toggleSidebar
    case setTheme(ThemePair)
    case cycleTheme
}
