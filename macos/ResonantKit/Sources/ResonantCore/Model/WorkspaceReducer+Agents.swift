func reduceAgents(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    []
}

public func projectStatus(_ tabs: [Tab]) -> AgentStatus {
    .idle
}
