func reduceProjects(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    switch command {
    case .configReloaded(let config):
        return reloadProjects(&state, from: config)
    case .selectProject(let project):
        guard state.selectedProject != project, state.projects.contains(where: { $0.id == project }) else { return [] }
        let previousTab = state.selectedProject.flatMap { state.selectedTab[$0] }
        state.selectedProject = project
        if state.selectedTab[project] == nil, let previousTab { return [.hide(previousTab), .persist] }
        return projectSelectionEffects(state)
    case .removeProject(let id):
        guard let project = state.projects.first(where: { $0.id == id }), state.tabs[id, default: []].isEmpty
        else { return [] }
        state.projects.removeAll { $0.id == id }
        state.tabs.removeValue(forKey: id)
        state.selectedTab.removeValue(forKey: id)
        state.panels.removeValue(forKey: id)
        guard state.selectedProject == id else { return [.forgetProject(project.cwd), .persist] }
        state.selectedProject = state.projects.first?.id
        return [.forgetProject(project.cwd)] + projectSelectionEffects(state)
    case .toggleSidebar:
        state.sidebarCollapsed.toggle()
        return [.persist]
    case .setTheme(let theme):
        state.theme = theme
        return [.applyTheme(theme)]
    case .cycleTheme:
        guard !state.themes.isEmpty else { return [] }
        let index = state.themes.firstIndex(of: state.theme) ?? -1
        let theme = state.themes[(index + 1) % state.themes.count]
        state.theme = theme
        return [.applyTheme(theme)]
    default:
        return []
    }
}

private func reloadProjects(_ state: inout WorkspaceState, from config: AberrantConfig) -> [Effect] {
    let available = Set(config.projects.map(\.id))
    let removed = state.projects.filter { !available.contains($0.id) }
    var effects: [Effect] = []
    for project in removed {
        let tabs = state.tabs.removeValue(forKey: project.id) ?? []
        effects += tabs.map { .discard($0.id) }
        state.selectedTab.removeValue(forKey: project.id)
        state.panels.removeValue(forKey: project.id)
    }
    state.projects = config.projects
    state.themes = config.themes

    let previousSelection = state.selectedProject
    if previousSelection.map(available.contains) != true {
        state.selectedProject = config.projects.first?.id
    }
    if state.selectedProject != previousSelection {
        effects += projectSelectionEffects(state)
    } else if !removed.isEmpty {
        effects.append(.persist)
    }
    return effects
}

private func projectSelectionEffects(_ state: WorkspaceState) -> [Effect] {
    guard let project = state.selectedProject, let tab = state.selectedTab[project] else { return [.persist] }
    return [.show(tab), .persist]
}
