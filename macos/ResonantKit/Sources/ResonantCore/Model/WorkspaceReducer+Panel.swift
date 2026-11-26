func reducePanel(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    []
}

public func activeSession(_ state: WorkspaceState, _ project: ProjectID) -> TabID? {
    nil
}

public func availableUpperModes(_ state: WorkspaceState, _ project: ProjectID) -> [UpperMode] {
    [.files, .changes]
}
