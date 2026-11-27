import Foundation

func reduceDocuments(_ state: inout WorkspaceState, _ command: WorkspaceCommand) -> [Effect] {
    switch command {
    case .open(let project, let content, let pin, let origin):
        openDocument(&state, project: project, content: content, pin: pin, origin: origin)
    case .pinTab(let id):
        updateDocumentTab(&state, id: id) { $0.isPreview = false }
    case .setUnsavedEdits(let id, let hasUnsavedEdits):
        updateDocumentTab(&state, id: id) { tab in
            tab.hasUnsavedEdits = hasUnsavedEdits
            if hasUnsavedEdits {
                tab.isPreview = false
            }
        }
    default:
        []
    }
}

private func openDocument(
    _ state: inout WorkspaceState, project: ProjectID, content: TabContent, pin: Bool, origin: TabID?
) -> [Effect] {
    if case .terminal = content { return [] }
    guard state.projects.contains(where: { $0.id == project }) else { return [] }

    var tabs = state.tabs[project, default: []]
    if let index = tabs.firstIndex(where: { $0.content == content }) {
        let id = tabs[index].id
        let needsPin = pin && tabs[index].isPreview
        if needsPin {
            state.tabs[project]?[index].isPreview = false
        }
        let effects = reduceTabs(&state, .selectTab(id))
        return effects.isEmpty && needsPin ? [.persist] : effects
    }

    let id = TabID(rawValue: UUID())
    let origin = origin ?? activeSession(state, project)
    let tab = Tab(id: id, project: project, content: content, origin: origin, isPreview: !pin)
    var effects: [Effect] = []
    if let index = tabs.firstIndex(where: \.isPreview) {
        effects.append(.discard(tabs[index].id))
        tabs[index] = tab
    } else {
        tabs.append(tab)
    }
    state.tabs[project] = tabs
    state.selectedProject = project
    state.selectedTab[project] = id
    return effects + [.materialize(id), .show(id), .persist]
}

private func updateDocumentTab(_ state: inout WorkspaceState, id: TabID, update: (inout Tab) -> Void) -> [Effect] {
    for (project, tabs) in state.tabs {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { continue }
        var tab = tabs[index]
        update(&tab)
        guard tab != tabs[index] else { return [] }
        state.tabs[project]?[index] = tab
        return [.persist]
    }
    return []
}
