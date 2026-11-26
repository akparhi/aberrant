public func reduce(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    switch command {
    case .configReloaded, .selectProject, .toggleSidebar, .setTheme, .cycleTheme:
        reduceProjects(&state, command)
    case .newTab, .selectTab, .closeTab, .closeOtherTabs, .closeTabsToRight, .moveTab, .renameTab:
        reduceTabs(&state, command)
    case .open, .pinTab, .setUnsavedEdits:
        reduceDocuments(&state, command)
    case .signal, .agentEvent:
        reduceAgents(&state, command)
    case .linkPullRequest, .unlinkPullRequest, .syncBranchLinks:
        reducePullRequests(&state, command)
    case .setPanelOpen, .setUpperMode, .setLowerMode, .setAreaCollapsed, .setPanelSplit, .setPanelWidth, .selectPullRequest:
        reducePanel(&state, command)
    }
}
