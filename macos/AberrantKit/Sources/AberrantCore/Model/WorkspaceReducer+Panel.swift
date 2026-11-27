func reducePanel(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    switch command {
    case .setPanelOpen(let project, let isOpen):
        updatePanel(&state, project) { $0.isOpen = isOpen }
    case .setUpperMode(let project, let mode):
        updatePanel(&state, project) { $0.upper = mode }
    case .setLowerMode(let project, let mode):
        updatePanel(&state, project) { $0.lower = mode }
    case .setAreaCollapsed(let project, let area, let collapsed):
        updatePanel(&state, project) { panel in
            if collapsed {
                panel.collapsed.insert(area)
            } else {
                panel.collapsed.remove(area)
            }
        }
    case .setPanelSplit(let project, let split):
        updatePanel(&state, project) { $0.split = split }
    case .setPanelWidth(let project, let width):
        updatePanel(&state, project) { $0.width = width }
    case .selectPullRequest(let project, let ref):
        updatePanel(&state, project) { $0.selectedPullRequest = ref }
    default:
        []
    }
}

private func updatePanel(
    _ state: inout WorkspaceState,
    _ project: ProjectID,
    _ update: (inout PanelState) -> Void
) -> [Effect] {
    let current = state.panels[project] ?? PanelState()
    var panel = current
    update(&panel)
    guard panel != current else { return [] }
    state.panels[project] = panel
    return [.persist]
}

public func activeSession(_ state: WorkspaceState, _ project: ProjectID) -> TabID? {
    activeTerminal(state, project)?.id
}

public func availableUpperModes(_ state: WorkspaceState, _ project: ProjectID) -> [UpperMode] {
    guard let terminal = activeTerminal(state, project), !terminal.session.pullRequests.isEmpty else {
        return [.files, .changes]
    }
    return [.files, .changes, .pullRequests]
}

private func activeTerminal(_ state: WorkspaceState, _ project: ProjectID) -> (id: TabID, session: TerminalSession)? {
    guard let tabs = state.tabs[project], let selectedID = state.selectedTab[project],
          let selected = tabs.first(where: { $0.id == selectedID }) else { return nil }
    if case .terminal(let session) = selected.content {
        return (selected.id, session)
    }
    guard let originID = selected.origin, let origin = tabs.first(where: { $0.id == originID }),
          case .terminal(let session) = origin.content else { return nil }
    return (origin.id, session)
}
