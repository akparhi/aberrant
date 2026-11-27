func reduceTabs(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    switch command {
    case .newTab(let project, let content, let id):
        guard state.projects.contains(where: { $0.id == project }), tabLocation(id, in: state) == nil else { return [] }
        state.tabs[project, default: []].append(Tab(id: id, project: project, content: content))
        state.selectedProject = project
        let show = selectTab(&state, in: project, at: state.tabs[project, default: []].count - 1)
        return [.materialize(id)] + show + [.persist]
    case .choose(let chooser, let content, let id):
        guard let (project, index) = tabLocation(chooser, in: state), state.tabs[project]?[index].content == .chooser,
              tabLocation(id, in: state) == nil else { return [] }
        state.tabs[project]?[index] = Tab(id: id, project: project, content: content)
        state.selectedProject = project
        return [.discard(chooser), .materialize(id)] + selectTab(&state, in: project, at: index) + [.persist]
    case .selectTab(let id):
        guard let (project, index) = tabLocation(id, in: state),
              state.selectedProject != project || state.selectedTab[project] != id else { return [] }
        state.selectedProject = project
        return selectTab(&state, in: project, at: index) + [.persist]
    case .closeTab(let id, let discardEdits):
        guard let (project, index) = tabLocation(id, in: state) else { return [] }
        return closeTabs(&state, in: project, ids: [id], fallbackIndex: index, discardEdits: discardEdits)
    case .closeOtherTabs(let id):
        guard let (project, _) = tabLocation(id, in: state) else { return [] }
        let ids = state.tabs[project, default: []].map(\.id).filter { $0 != id }
        return closeTabs(&state, in: project, ids: Set(ids), fallbackIndex: 0)
    case .closeTabsToRight(let id):
        guard let (project, index) = tabLocation(id, in: state) else { return [] }
        let ids = state.tabs[project, default: []].dropFirst(index + 1).map(\.id)
        return closeTabs(&state, in: project, ids: Set(ids), fallbackIndex: index)
    case .moveTab(let id, let target):
        guard let (project, index) = tabLocation(id, in: state), var tabs = state.tabs[project] else { return [] }
        let destination = min(max(target, 0), tabs.count - 1)
        guard index != destination else { return [] }
        let tab = tabs.remove(at: index)
        tabs.insert(tab, at: destination)
        state.tabs[project] = tabs
        return [.persist]
    case .renameTab(let id, let title):
        guard let (project, index) = tabLocation(id, in: state),
              state.tabs[project]?[index].titleOverride != title else { return [] }
        state.tabs[project]?[index].titleOverride = title
        return [.persist]
    default:
        return []
    }
}

private func tabLocation(_ id: TabID, in state: WorkspaceState) -> (ProjectID, Int)? {
    for (project, tabs) in state.tabs {
        if let index = tabs.firstIndex(where: { $0.id == id }) {
            return (project, index)
        }
    }
    return nil
}

private func selectTab(_ state: inout WorkspaceState, in project: ProjectID, at index: Int) -> [Effect] {
    guard var tab = state.tabs[project]?[index] else { return [] }
    state.selectedTab[project] = tab.id
    guard state.selectedProject == project else { return [] }
    if case .terminal(var session) = tab.content {
        session.passive.unread = false
        for index in session.agents.indices {
            session.agents[index].activity.unread = false
        }
        tab.content = .terminal(session)
        state.tabs[project]?[index] = tab
    }
    return [.show(tab.id)]
}

private func closeTabs(
    _ state: inout WorkspaceState, in project: ProjectID, ids: Set<TabID>, fallbackIndex: Int, discardEdits: Bool = false
) -> [Effect] {
    guard !ids.isEmpty, let tabs = state.tabs[project] else { return [] }
    let closing = tabs.filter { ids.contains($0.id) }
    if !discardEdits {
        let confirmations = closing.filter(\.hasUnsavedEdits).map { Effect.confirmDiscardEdits($0.id) }
        guard confirmations.isEmpty else { return confirmations }
    }

    let remaining = tabs.filter { !ids.contains($0.id) }
    state.tabs[project] = remaining
    var effects = closing.map { Effect.discard($0.id) }
    if let selected = state.selectedTab[project], ids.contains(selected) {
        if remaining.isEmpty {
            state.selectedTab[project] = nil
        } else {
            effects += selectTab(&state, in: project, at: min(fallbackIndex, remaining.count - 1))
        }
    }
    return effects + [.persist]
}
